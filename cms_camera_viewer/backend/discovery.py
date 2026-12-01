"""Local & VPN (Tailscale) network discovery: ONVIF WS-Discovery + async port scanner."""

from __future__ import annotations

import asyncio
import ipaddress
import re
import socket
import subprocess
import uuid
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Optional
from urllib.parse import unquote, urlparse

WS_MULTICAST_ADDR = ("239.255.255.250", 3702)
DEFAULT_SCAN_PORTS = [554, 80, 8000, 37777]
MAX_SCAN_HOSTS = 1024
PORT_SCAN_CONCURRENCY = 128

_TAILSCALE_NET = ipaddress.IPv4Network("100.64.0.0/10")


def _is_tailscale_ip(ip_str: str) -> bool:
    try:
        return ipaddress.IPv4Address(ip_str) in _TAILSCALE_NET
    except ValueError:
        return False


def get_local_network_interfaces() -> list[dict[str, Any]]:
    """Return active non-loopback IPv4 interfaces and suggested /24 scan subnets."""
    seen_ips: set[str] = set()
    interfaces: list[dict[str, Any]] = []

    def _add_iface(ip_str: str, label: str = "") -> None:
        if not ip_str or ip_str in seen_ips or ip_str.startswith("127.") or ip_str.startswith("169.254."):
            return
        try:
            addr = ipaddress.IPv4Address(ip_str)
        except ValueError:
            return
        seen_ips.add(ip_str)
        net = ipaddress.IPv4Network(f"{ip_str}/24", strict=False)
        is_ts = addr in _TAILSCALE_NET
        interfaces.append(
            {
                "ip": ip_str,
                "subnet": str(net),
                "is_tailscale": is_ts,
                "name": label or ("Tailscale VPN" if is_ts else "Yerel Ağ"),
            }
        )

    # Windows ipconfig provides adapter names cleanly without external packages.
    try:
        raw = subprocess.check_output(
            ["ipconfig"],
            text=True,
            encoding="utf-8",
            errors="ignore",
            timeout=3,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        current_adapter = ""
        for line in raw.splitlines():
            stripped = line.strip()
            if line and not line.startswith(" ") and line.rstrip().endswith(":"):
                current_adapter = line.rstrip(": \r\n")
            elif "IPv4" in stripped and ":" in stripped:
                ip_part = stripped.split(":", 1)[1].strip()
                ip_match = re.search(r"(\d+\.\d+\.\d+\.\d+)", ip_part)
                if ip_match:
                    _add_iface(ip_match.group(1), current_adapter)
    except Exception:
        pass

    # Fallback / supplement via socket.getaddrinfo
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            _add_iface(str(info[4][0]))
    except Exception:
        pass

    # Also try ifaddr if installed via WSDiscovery
    try:
        import ifaddr

        for adapter in ifaddr.get_adapters():
            for ip_obj in adapter.ips:
                if isinstance(ip_obj.ip, str):
                    _add_iface(ip_obj.ip, adapter.nice_name or adapter.name)
    except Exception:
        pass

    return interfaces


def _parse_scopes(scopes: list[str]) -> dict[str, str]:
    """Extract manufacturer, model, name, and device type hints from ONVIF scopes."""
    manufacturer = ""
    model = ""
    name = ""
    device_type = "camera"

    for scope in scopes:
        decoded = unquote(str(scope))
        lower = decoded.lower()
        if "onvif://www.onvif.org/hardware/" in lower:
            model = decoded.split("/hardware/", 1)[1].strip("/")
        elif "onvif://www.onvif.org/manufacturer/" in lower:
            manufacturer = decoded.split("/manufacturer/", 1)[1].strip("/")
        elif "onvif://www.onvif.org/name/" in lower:
            name = decoded.split("/name/", 1)[1].strip("/")
        elif "onvif://www.onvif.org/type/" in lower:
            type_val = decoded.split("/type/", 1)[1].lower()
            if "nvr" in type_val or "dvr" in type_val or "storage" in type_val:
                device_type = "nvr"

        if any(tok in lower for tok in ("nvr", "dvr", "network_video_recorder")):
            device_type = "nvr"

    if not manufacturer and name:
        first_token = name.split()[0]
        if first_token.isalpha() and len(first_token) >= 3:
            manufacturer = first_token

    return {
        "manufacturer": manufacturer,
        "model": model,
        "name": name,
        "device_type": device_type,
    }


def _extract_ip_and_port(xaddrs: list[str]) -> tuple[str, int, str]:
    """Pick the best IPv4 XAddr and extract (ip, port, url)."""
    for xaddr in xaddrs:
        parsed = urlparse(xaddr.strip())
        host = parsed.hostname or ""
        try:
            ipaddress.IPv4Address(host)
        except ValueError:
            continue
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        return host, port, xaddr.strip()
    return "", 80, xaddrs[0].strip() if xaddrs else ""


def _wsdiscovery_library_probe(timeout: float) -> list[dict[str, Any]]:
    """Run WSDiscovery library probe synchronously in a worker thread."""
    from wsdiscovery import QName
    from wsdiscovery.discovery import ThreadedWSDiscovery

    results: list[dict[str, Any]] = []
    wsd = ThreadedWSDiscovery()
    wsd.start()
    try:
        services = wsd.searchServices(
            types=[
                QName("http://www.onvif.org/ver10/network/wsdl", "NetworkVideoTransmitter"),
                QName("http://www.onvif.org/ver10/device/wsdl", "Device"),
            ],
            timeout=max(1, int(round(timeout))),
        )
        for svc in services:
            xaddrs = [str(x) for x in (svc.getXAddrs() or [])]
            scopes = [str(s) for s in (svc.getScopes() or [])]
            ip, port, onvif_url = _extract_ip_and_port(xaddrs)
            if not ip:
                continue
            meta = _parse_scopes(scopes)
            results.append(
                {
                    "ip": ip,
                    "port": port,
                    "onvif_url": onvif_url,
                    "name": meta["name"] or f"ONVIF Cihaz ({ip})",
                    "manufacturer": meta["manufacturer"],
                    "model": meta["model"],
                    "device_type": meta["device_type"],
                    "discovery_method": "onvif",
                    "open_ports": [port],
                    "is_tailscale": _is_tailscale_ip(ip),
                }
            )
    finally:
        try:
            wsd.stop()
        except Exception:
            pass
    return results


def _raw_udp_multicast_probe(timeout: float) -> list[dict[str, Any]]:
    """Send direct UDP WS-Discovery Probes per local IPv4 interface for Windows reliability."""
    msg_id = uuid.uuid4()
    probe_xml = f"""<?xml version="1.0" encoding="utf-8"?>
<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope"
            xmlns:w="http://schemas.xmlsoap.org/ws/2005/04/discovery"
            xmlns:d="http://www.onvif.org/ver10/network/wsdl">
  <e:Header>
    <w:MessageID>uuid:{msg_id}</w:MessageID>
    <w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>
    <w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action>
  </e:Header>
  <e:Body>
    <w:Probe>
      <w:Types>d:NetworkVideoTransmitter</w:Types>
    </w:Probe>
  </e:Body>
</e:Envelope>""".encode("utf-8")

    bind_ips = ["0.0.0.0"] + [
        iface["ip"] for iface in get_local_network_interfaces() if not iface["is_tailscale"]
    ]
    found: dict[str, dict[str, Any]] = {}

    for bind_ip in bind_ips:
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
        try:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 2)
            if bind_ip != "0.0.0.0":
                sock.setsockopt(
                    socket.IPPROTO_IP,
                    socket.IP_MULTICAST_IF,
                    socket.inet_aton(bind_ip),
                )
            sock.settimeout(min(timeout, 2.0))
            sock.bind((bind_ip, 0))
            sock.sendto(probe_xml, WS_MULTICAST_ADDR)

            while True:
                try:
                    data, addr = sock.recvfrom(65535)
                except socket.timeout:
                    break
                parsed = _parse_probe_match_xml(data, addr[0])
                if parsed and parsed["ip"] not in found:
                    found[parsed["ip"]] = parsed
        except OSError:
            continue
        finally:
            sock.close()

    return list(found.values())


def _parse_probe_match_xml(payload: bytes, fallback_ip: str) -> Optional[dict[str, Any]]:
    """Parse raw WS-Discovery ProbeMatches SOAP response."""
    try:
        root = ET.fromstring(payload)
    except ET.ParseError:
        return None

    xaddrs: list[str] = []
    scopes: list[str] = []
    for elem in root.iter():
        tag = elem.tag.split("}")[-1]
        if tag == "XAddrs" and elem.text:
            xaddrs.extend(elem.text.strip().split())
        elif tag == "Scopes" and elem.text:
            scopes.extend(elem.text.strip().split())

    ip, port, onvif_url = _extract_ip_and_port(xaddrs)
    if not ip:
        ip = fallback_ip
        onvif_url = f"http://{ip}:{port}/onvif/device_service"
    meta = _parse_scopes(scopes)
    return {
        "ip": ip,
        "port": port,
        "onvif_url": onvif_url,
        "name": meta["name"] or f"ONVIF Cihaz ({ip})",
        "manufacturer": meta["manufacturer"],
        "model": meta["model"],
        "device_type": meta["device_type"],
        "discovery_method": "onvif",
        "open_ports": [port],
        "is_tailscale": _is_tailscale_ip(ip),
    }


async def discover_onvif(timeout: float = 3.0) -> list[dict[str, Any]]:
    """Run Stage 1 ONVIF WS-Discovery combining WSDiscovery and per-NIC multicast."""
    loop = asyncio.get_running_loop()
    merged: dict[str, dict[str, Any]] = {}

    with ThreadPoolExecutor(max_workers=2) as pool:
        lib_future = loop.run_in_executor(pool, _wsdiscovery_library_probe, timeout)
        raw_future = loop.run_in_executor(pool, _raw_udp_multicast_probe, timeout)
        lib_res, raw_res = await asyncio.gather(
            lib_future, raw_future, return_exceptions=True
        )

    for res in (lib_res, raw_res):
        if isinstance(res, list):
            for item in res:
                merged.setdefault(item["ip"], item)

    return list(merged.values())


def parse_ip_targets(target_spec: str) -> list[str]:
    """Expand CIDR, dash ranges (192.168.1.1-254), or comma-separated IP lists."""
    hosts: list[str] = []
    seen: set[str] = set()

    def _push(ip_str: str) -> None:
        if ip_str not in seen and len(hosts) < MAX_SCAN_HOSTS:
            seen.add(ip_str)
            hosts.append(ip_str)

    for raw_part in (target_spec or "").split(","):
        part = raw_part.strip()
        if not part:
            continue
        if "/" in part:
            net = ipaddress.IPv4Network(part, strict=False)
            for addr in net.hosts():
                _push(str(addr))
                if len(hosts) >= MAX_SCAN_HOSTS:
                    break
        elif "-" in part:
            # Supports 192.168.1.1-254 or 192.168.1.10-192.168.1.50
            left, right = part.split("-", 1)
            left = left.strip()
            right = right.strip()
            start_ip = ipaddress.IPv4Address(left)
            if "." in right:
                end_ip = ipaddress.IPv4Address(right)
            else:
                prefix = left.rsplit(".", 1)[0]
                end_ip = ipaddress.IPv4Address(f"{prefix}.{int(right)}")
            start_int, end_int = int(start_ip), int(end_ip)
            if start_int > end_int:
                start_int, end_int = end_int, start_int
            for val in range(start_int, end_int + 1):
                _push(str(ipaddress.IPv4Address(val)))
                if len(hosts) >= MAX_SCAN_HOSTS:
                    break
        else:
            addr = ipaddress.IPv4Address(part)
            _push(str(addr))

    return hosts


async def _probe_tcp_port(
    ip: str, port: int, timeout: float, sem: asyncio.Semaphore
) -> Optional[tuple[str, int]]:
    async with sem:
        try:
            conn = asyncio.open_connection(ip, port)
            _, writer = await asyncio.wait_for(conn, timeout=timeout)
            writer.close()
            try:
                await writer.wait_closed()
            except Exception:
                pass
            return (ip, port)
        except Exception:
            return None


def _infer_vendor_hint(open_ports: list[int]) -> tuple[str, str]:
    if 8000 in open_ports and 37777 not in open_ports:
        return "Hikvision (Tahmini)", "nvr" if 554 in open_ports else "camera"
    if 37777 in open_ports:
        return "Dahua (Tahmini)", "nvr" if 554 in open_ports else "camera"
    return "", "camera"


async def scan_subnet_ports(
    subnet: str,
    ports: Optional[list[int]] = None,
    timeout: float = 0.6,
) -> list[dict[str, Any]]:
    """Run Stage 2 fast asynchronous TCP port scan across target IPs/CIDR."""
    target_ports = ports or list(DEFAULT_SCAN_PORTS)
    ips = parse_ip_targets(subnet)
    if not ips:
        return []

    sem = asyncio.Semaphore(PORT_SCAN_CONCURRENCY)
    tasks = [
        _probe_tcp_port(ip, port, timeout, sem)
        for ip in ips
        for port in target_ports
    ]
    results = await asyncio.gather(*tasks)

    open_by_ip: dict[str, list[int]] = {}
    for item in results:
        if item is not None:
            ip, port = item
            open_by_ip.setdefault(ip, []).append(port)

    devices: list[dict[str, Any]] = []
    for ip, open_ports in open_by_ip.items():
        open_ports.sort()
        # Require RTSP (554) or known NVR/camera SDK ports (8000, 37777),
        # or port 80 when scanning explicit single/Tailscale hosts.
        if not any(p in open_ports for p in (554, 8000, 37777)) and len(ips) > 16:
            continue
        vendor_hint, dev_type = _infer_vendor_hint(open_ports)
        http_port = 80 if 80 in open_ports else (open_ports[0] if open_ports else 80)
        devices.append(
            {
                "ip": ip,
                "port": http_port,
                "onvif_url": f"http://{ip}:{http_port}/onvif/device_service",
                "name": f"RTSP / Genel IP Cihazı ({ip})",
                "manufacturer": vendor_hint,
                "model": "",
                "device_type": dev_type,
                "discovery_method": "port_scan",
                "open_ports": open_ports,
                "is_tailscale": _is_tailscale_ip(ip),
            }
        )
    return devices


async def run_discovery(
    subnet: str = "",
    enable_onvif: bool = True,
    enable_port_scan: bool = True,
    timeout: float = 3.0,
    ports: Optional[list[int]] = None,
) -> list[dict[str, Any]]:
    """Run combined ONVIF WS-Discovery and fallback port/RTSP subnet scan."""
    onvif_hits: list[dict[str, Any]] = []
    port_hits: list[dict[str, Any]] = []

    coros = []
    if enable_onvif:
        coros.append(discover_onvif(timeout=timeout))
    if enable_port_scan and subnet.strip():
        coros.append(scan_subnet_ports(subnet=subnet.strip(), ports=ports))

    if not coros:
        return []

    results = await asyncio.gather(*coros, return_exceptions=True)
    idx = 0
    if enable_onvif:
        if isinstance(results[idx], list):
            onvif_hits = results[idx]
        idx += 1
    if enable_port_scan and subnet.strip():
        if isinstance(results[idx], list):
            port_hits = results[idx]

    merged: dict[str, dict[str, Any]] = {}
    for item in onvif_hits:
        merged[item["ip"]] = item

    for item in port_hits:
        ip = item["ip"]
        if ip in merged:
            existing_ports = set(merged[ip].get("open_ports", []))
            existing_ports.update(item.get("open_ports", []))
            merged[ip]["open_ports"] = sorted(existing_ports)
        else:
            merged[ip] = item

    return sorted(merged.values(), key=lambda d: ipaddress.IPv4Address(d["ip"]))
