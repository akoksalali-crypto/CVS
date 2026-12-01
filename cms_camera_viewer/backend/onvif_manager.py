"""ONVIF device probing, multi-channel NVR stream extraction, RTSP fallback, and PTZ."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import os
import re
import site
import sys
import threading
import uuid
from typing import Any, Optional
from urllib.parse import quote, urlparse, urlunparse

from onvif import ONVIFCamera

_PTZ_CACHE_LOCK = threading.Lock()
_PTZ_CACHE: dict[tuple[str, int, str, str, str], tuple[ONVIFCamera, Any, str]] = {}

_DIRECTION_VECTORS: dict[str, tuple[float, float, float]] = {
    "up": (0.0, 1.0, 0.0),
    "down": (0.0, -1.0, 0.0),
    "left": (-1.0, 0.0, 0.0),
    "right": (1.0, 0.0, 0.0),
    "up_left": (-0.7, 0.7, 0.0),
    "up_right": (0.7, 0.7, 0.0),
    "down_left": (-0.7, -0.7, 0.0),
    "down_right": (0.7, -0.7, 0.0),
    "zoom_in": (0.0, 0.0, 1.0),
    "zoom_out": (0.0, 0.0, -1.0),
}

# Brand RTSP URL templates: (brand_name, is_multi_channel, main_tpl, sub_tpl)
_RTSP_BRAND_TEMPLATES: list[tuple[str, bool, str, str]] = [
    (
        "Hikvision",
        True,
        "/Streaming/Channels/{ch}01",
        "/Streaming/Channels/{ch}02",
    ),
    (
        "Hikvision (Legacy)",
        True,
        "/h264/ch{ch:02d}/main/av_stream",
        "/h264/ch{ch:02d}/sub/av_stream",
    ),
    (
        "Dahua",
        True,
        "/cam/realmonitor?channel={ch}&subtype=0",
        "/cam/realmonitor?channel={ch}&subtype=1",
    ),
    (
        "Uniview",
        True,
        "/unicast/c{ch}/s0/live",
        "/unicast/c{ch}/s1/live",
    ),
    (
        "Uniview (Media)",
        False,
        "/media/video1",
        "/media/video2",
    ),
    (
        "ONVIF / Generic",
        False,
        "/stream1",
        "/stream2",
    ),
    (
        "ONVIF (Alt)",
        False,
        "/onvif1",
        "/onvif2",
    ),
    (
        "Reolink",
        False,
        "/h264Preview_01_main",
        "/h264Preview_01_sub",
    ),
    (
        "Genel / Live",
        False,
        "/live/ch00_0",
        "/live/ch00_1",
    ),
]


def _find_wsdl_dir() -> Optional[str]:
    """Locate ONVIF WSDL directory across venv, site-packages, and local backend folder."""
    import onvif as onvif_pkg

    candidates: list[str] = [
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "wsdl"),
        os.path.join(os.path.dirname(onvif_pkg.__file__), "wsdl"),
        os.path.join(sys.prefix, "wsdl"),
        os.path.join(sys.prefix, "Lib", "site-packages", "wsdl"),
        os.path.join(sys.prefix, "lib", f"python{sys.version_info.major}.{sys.version_info.minor}", "site-packages", "wsdl"),
    ]
    for sp in site.getsitepackages():
        candidates.append(os.path.join(sp, "wsdl"))
        candidates.append(os.path.join(sp, "onvif", "wsdl"))

    # Also check parent dirs in case pip installed data_files under venv root.
    for candidate in candidates:
        if os.path.isfile(os.path.join(candidate, "devicemgmt.wsdl")):
            return candidate
    return None


def embed_rtsp_credentials(url: str, username: str, password: str) -> str:
    """Safely embed URL-encoded credentials into an RTSP URL without double-encoding."""
    if not url:
        return ""
    if not username:
        return url
    parsed = urlparse(url.strip())
    if not parsed.scheme or not parsed.hostname:
        return url

    host = parsed.hostname
    if ":" in host and not host.startswith("["):
        host = f"[{host}]"
    port_part = f":{parsed.port}" if parsed.port else ""
    user_enc = quote(username, safe="")
    pass_enc = quote(password or "", safe="")
    netloc = f"{user_enc}:{pass_enc}@{host}{port_part}"
    return urlunparse(
        (
            parsed.scheme,
            netloc,
            parsed.path,
            parsed.params,
            parsed.query,
            parsed.fragment,
        )
    )


def _attr_or_key(obj: Any, name: str, default: Any = None) -> Any:
    if obj is None:
        return default
    if isinstance(obj, dict):
        return obj.get(name, default)
    return getattr(obj, name, default)


def _extract_channel_key(profile: Any, fallback_idx: int) -> tuple[str, int]:
    """Derive a stable channel grouping key and numeric index from an ONVIF profile."""
    vsc = _attr_or_key(profile, "VideoSourceConfiguration")
    source_token = _attr_or_key(vsc, "SourceToken") or _attr_or_key(vsc, "token")
    if source_token:
        match = re.search(r"(\d+)", str(source_token))
        idx = int(match.group(1)) if match else fallback_idx
        return (f"src:{source_token}", idx)

    name = str(_attr_or_key(profile, "Name") or "")
    token = str(_attr_or_key(profile, "token") or "")
    for candidate in (token, name):
        match = re.search(r"(?:ch|channel|cam|video)[_\-\s]*0*(\d+)", candidate, re.I)
        if match:
            idx = int(match.group(1))
            return (f"idx:{idx}", idx)

    return (f"profile:{token or fallback_idx}", fallback_idx)


def _profile_resolution(profile: Any) -> tuple[int, int, str]:
    vec = _attr_or_key(profile, "VideoEncoderConfiguration")
    res = _attr_or_key(vec, "Resolution")
    width = int(_attr_or_key(res, "Width") or 0)
    height = int(_attr_or_key(res, "Height") or 0)
    label = f"{width}x{height}" if width > 0 and height > 0 else ""
    return width, height, label


def group_onvif_profiles_into_channels(profiles: list[Any]) -> list[dict[str, Any]]:
    """Group ONVIF media profiles by video source into logical channels with main/sub."""
    grouped: dict[str, dict[str, Any]] = {}

    for pos, profile in enumerate(profiles, start=1):
        key, idx = _extract_channel_key(profile, pos)
        width, height, res_label = _profile_resolution(profile)
        area = width * height
        token = str(_attr_or_key(profile, "token") or "")
        name = str(_attr_or_key(profile, "Name") or f"Kanal {idx}")
        ptz_cfg = _attr_or_key(profile, "PTZConfiguration")
        ptz_supported = ptz_cfg is not None

        entry = {
            "token": token,
            "name": name,
            "area": area,
            "resolution": res_label,
            "ptz_supported": ptz_supported,
        }
        bucket = grouped.setdefault(
            key,
            {"channel_index": idx, "items": []},
        )
        bucket["items"].append(entry)

    channels: list[dict[str, Any]] = []
    sorted_buckets = sorted(grouped.values(), key=lambda b: b["channel_index"])
    for seq, bucket in enumerate(sorted_buckets, start=1):
        items = sorted(bucket["items"], key=lambda x: x["area"], reverse=True)
        main_item = items[0]
        sub_item = items[-1] if len(items) > 1 else items[0]

        clean_name = re.sub(
            r"[\s_\-]*(main|sub|extra|minor|major|stream\s*\d*)$",
            "",
            main_item["name"],
            flags=re.I,
        ).strip()
        if not clean_name:
            clean_name = f"Kanal {seq}"

        channels.append(
            {
                "channel_index": seq,
                "name": clean_name,
                "profile_token_main": main_item["token"],
                "profile_token_sub": sub_item["token"],
                "resolution_main": main_item["resolution"],
                "resolution_sub": sub_item["resolution"],
                "ptz_supported": any(i["ptz_supported"] for i in items),
                "enabled": True,
            }
        )
    return channels


def _create_onvif_camera(
    ip: str, port: int, username: str, password: str, onvif_url: str = ""
) -> ONVIFCamera:
    """Create an ONVIFCamera instance resolving WSDL paths safely."""
    target_port = port
    if onvif_url:
        parsed = urlparse(onvif_url)
        if parsed.port:
            target_port = parsed.port
        elif parsed.scheme == "https":
            target_port = 443

    wsdl_dir = _find_wsdl_dir()
    kwargs: dict[str, Any] = {}
    if wsdl_dir:
        kwargs["wsdl_dir"] = wsdl_dir
    return ONVIFCamera(ip, target_port, username or "", password or "", **kwargs)


def _probe_onvif_sync(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
) -> dict[str, Any]:
    """Connect synchronously via onvif-zeep and pull device info + main/sub stream URIs."""
    cam = _create_onvif_camera(ip, port, username, password, onvif_url)

    manufacturer = ""
    model = ""
    try:
        dev_info = cam.devicemgmt.GetDeviceInformation()
        manufacturer = str(_attr_or_key(dev_info, "Manufacturer") or "")
        model = str(_attr_or_key(dev_info, "Model") or "")
    except Exception:
        pass

    media_service = cam.create_media_service()
    profiles = media_service.GetProfiles() or []
    if not profiles:
        raise RuntimeError("ONVIF GetProfiles boş döndü")

    channels = group_onvif_profiles_into_channels(profiles)
    stream_setup = {
        "Stream": "RTP-Unicast",
        "Transport": {"Protocol": "RTSP"},
    }

    for ch in channels:
        main_uri = ""
        sub_uri = ""
        try:
            res_main = media_service.GetStreamUri(
                {"StreamSetup": stream_setup, "ProfileToken": ch["profile_token_main"]}
            )
            main_uri = str(_attr_or_key(res_main, "Uri") or "")
        except Exception:
            main_uri = ""

        if ch["profile_token_sub"] == ch["profile_token_main"]:
            sub_uri = main_uri
        else:
            try:
                res_sub = media_service.GetStreamUri(
                    {"StreamSetup": stream_setup, "ProfileToken": ch["profile_token_sub"]}
                )
                sub_uri = str(_attr_or_key(res_sub, "Uri") or "")
            except Exception:
                sub_uri = main_uri

        ch["main_stream_url"] = embed_rtsp_credentials(main_uri, username, password)
        ch["sub_stream_url"] = embed_rtsp_credentials(
            sub_uri or main_uri, username, password
        )

    valid_channels = [c for c in channels if c["main_stream_url"]]
    if not valid_channels:
        raise RuntimeError("ONVIF üzerinden geçerli RTSP URI alınamadı")

    device_type = "nvr" if len(valid_channels) > 1 else "camera"
    if any(tok in f"{manufacturer} {model}".lower() for tok in ("nvr", "dvr", "recorder")):
        device_type = "nvr"

    return {
        "method": "onvif",
        "device_type": device_type,
        "manufacturer": manufacturer,
        "model": model,
        "channels": valid_channels,
    }


def _build_digest_header(
    method: str, uri: str, username: str, password: str, challenge: str
) -> str:
    """Compute HTTP/RTSP Digest Authorization header."""
    params: dict[str, str] = {}
    for match in re.finditer(r'(\w+)=(?:"([^"]*)"|([^\s,]+))', challenge):
        params[match.group(1)] = match.group(2) if match.group(2) is not None else match.group(3)

    realm = params.get("realm", "")
    nonce = params.get("nonce", "")
    qop = params.get("qop", "")

    ha1 = hashlib.md5(f"{username}:{realm}:{password}".encode("utf-8")).hexdigest()
    ha2 = hashlib.md5(f"{method}:{uri}".encode("utf-8")).hexdigest()

    if "auth" in qop.split(","):
        nc = "00000001"
        cnonce = uuid.uuid4().hex[:16]
        response = hashlib.md5(
            f"{ha1}:{nonce}:{nc}:{cnonce}:auth:{ha2}".encode("utf-8")
        ).hexdigest()
        return (
            f'Digest username="{username}", realm="{realm}", nonce="{nonce}", '
            f'uri="{uri}", response="{response}", qop=auth, nc={nc}, cnonce="{cnonce}"'
        )

    response = hashlib.md5(f"{ha1}:{nonce}:{ha2}".encode("utf-8")).hexdigest()
    return (
        f'Digest username="{username}", realm="{realm}", nonce="{nonce}", '
        f'uri="{uri}", response="{response}"'
    )


async def _rtsp_describe(
    ip: str,
    rtsp_port: int,
    path: str,
    username: str,
    password: str,
    timeout: float = 1.5,
) -> Optional[int]:
    """Send an RTSP DESCRIBE request (supporting Basic & Digest auth) and return status code."""
    uri = f"rtsp://{ip}:{rtsp_port}{path}"
    try:
        reader, writer = await asyncio.wait_for(
            asyncio.open_connection(ip, rtsp_port), timeout=timeout
        )
    except Exception:
        return None

    async def _send_describe(cseq: int, auth_header: str = "") -> tuple[int, dict[str, str]]:
        lines = [
            f"DESCRIBE {uri} RTSP/1.0",
            f"CSeq: {cseq}",
            "User-Agent: CMSCameraViewer/1.0",
            "Accept: application/sdp",
        ]
        if auth_header:
            lines.append(f"Authorization: {auth_header}")
        req = ("\r\n".join(lines) + "\r\n\r\n").encode("utf-8")
        writer.write(req)
        await writer.drain()

        raw_resp = b""
        while b"\r\n\r\n" not in raw_resp:
            chunk = await asyncio.wait_for(reader.read(4096), timeout=timeout)
            if not chunk:
                break
            raw_resp += chunk
            if len(raw_resp) > 16384:
                break

        header_block = raw_resp.split(b"\r\n\r\n", 1)[0].decode("utf-8", errors="ignore")
        header_lines = header_block.splitlines()
        if not header_lines:
            return 0, {}
        status_match = re.match(r"RTSP/\d+\.\d+\s+(\d+)", header_lines[0])
        status_code = int(status_match.group(1)) if status_match else 0
        headers: dict[str, str] = {}
        for hline in header_lines[1:]:
            if ":" in hline:
                k, v = hline.split(":", 1)
                headers[k.strip().lower()] = v.strip()
        return status_code, headers

    try:
        status, headers = await _send_describe(1)
        if status == 401 and username:
            www_auth = headers.get("www-authenticate", "")
            auth_val = ""
            if www_auth.lower().startswith("digest"):
                auth_val = _build_digest_header(
                    "DESCRIBE", uri, username, password, www_auth
                )
            elif www_auth.lower().startswith("basic"):
                token = base64.b64encode(
                    f"{username}:{password}".encode("utf-8")
                ).decode("ascii")
                auth_val = f"Basic {token}"
            if auth_val:
                status, _ = await _send_describe(2, auth_val)
        return status
    except Exception:
        return None
    finally:
        writer.close()
        try:
            await writer.wait_closed()
        except Exception:
            pass


async def _probe_rtsp_templates(
    ip: str,
    rtsp_port: int,
    username: str,
    password: str,
    max_channels: int = 32,
) -> dict[str, Any]:
    """Fallback RTSP brand template detector supporting single and multi-channel NVRs."""
    for brand_name, is_multi, main_tpl, sub_tpl in _RTSP_BRAND_TEMPLATES:
        first_main_path = main_tpl.format(ch=1)
        status = await _rtsp_describe(ip, rtsp_port, first_main_path, username, password)
        if status != 200:
            continue

        channels: list[dict[str, Any]] = []
        if not is_multi:
            first_sub_path = sub_tpl.format(ch=1)
            sub_ok = (
                await _rtsp_describe(ip, rtsp_port, first_sub_path, username, password)
                == 200
            )
            main_url = embed_rtsp_credentials(
                f"rtsp://{ip}:{rtsp_port}{first_main_path}", username, password
            )
            sub_url = (
                embed_rtsp_credentials(
                    f"rtsp://{ip}:{rtsp_port}{first_sub_path}", username, password
                )
                if sub_ok
                else main_url
            )
            channels.append(
                {
                    "channel_index": 1,
                    "name": "Kanal 1",
                    "profile_token_main": "",
                    "profile_token_sub": "",
                    "main_stream_url": main_url,
                    "sub_stream_url": sub_url,
                    "resolution_main": "",
                    "resolution_sub": "",
                    "ptz_supported": False,
                    "enabled": True,
                }
            )
            return {
                "method": f"rtsp_template ({brand_name})",
                "device_type": "camera",
                "manufacturer": brand_name.split(" (")[0],
                "model": "",
                "channels": channels,
            }

        # Multi-channel NVR: probe sequentially, stop after 2 consecutive misses
        consecutive_misses = 0
        for ch in range(1, max_channels + 1):
            main_path = main_tpl.format(ch=ch)
            ch_status = (
                200
                if ch == 1
                else await _rtsp_describe(ip, rtsp_port, main_path, username, password)
            )
            if ch_status == 200:
                consecutive_misses = 0
                sub_path = sub_tpl.format(ch=ch)
                sub_ok = (
                    await _rtsp_describe(ip, rtsp_port, sub_path, username, password)
                    == 200
                )
                main_url = embed_rtsp_credentials(
                    f"rtsp://{ip}:{rtsp_port}{main_path}", username, password
                )
                sub_url = (
                    embed_rtsp_credentials(
                        f"rtsp://{ip}:{rtsp_port}{sub_path}", username, password
                    )
                    if sub_ok
                    else main_url
                )
                channels.append(
                    {
                        "channel_index": ch,
                        "name": f"Kanal {ch}",
                        "profile_token_main": "",
                        "profile_token_sub": "",
                        "main_stream_url": main_url,
                        "sub_stream_url": sub_url,
                        "resolution_main": "",
                        "resolution_sub": "",
                        "ptz_supported": False,
                        "enabled": True,
                    }
                )
            else:
                consecutive_misses += 1
                if ch > 1 and consecutive_misses >= 2:
                    break

        if channels:
            return {
                "method": f"rtsp_template ({brand_name})",
                "device_type": "nvr" if len(channels) > 1 else "camera",
                "manufacturer": brand_name.split(" (")[0],
                "model": "",
                "channels": channels,
            }

    raise RuntimeError(
        "Cihazdan ONVIF veya standart RTSP şablonlarıyla (Hikvision/Dahua/Uniview/Genel) akış doğrulanamadı."
    )


async def probe_device_channels(
    ip: str,
    port: int = 80,
    onvif_url: str = "",
    username: str = "",
    password: str = "",
    rtsp_port: int = 554,
    max_channels: int = 32,
) -> dict[str, Any]:
    """Probe an NVR or IP camera via ONVIF first, falling back to RTSP templates."""
    onvif_error = ""
    try:
        result = await asyncio.to_thread(
            _probe_onvif_sync, ip, port, onvif_url, username, password
        )
        result["warning"] = ""
        return result
    except Exception as exc:
        onvif_error = str(exc)

    fallback = await _probe_rtsp_templates(
        ip=ip,
        rtsp_port=rtsp_port,
        username=username,
        password=password,
        max_channels=max_channels,
    )
    fallback["warning"] = f"ONVIF başarısız oldu ({onvif_error}); RTSP şablonu ile bağlanıldı."
    return fallback


def _get_ptz_service(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
    profile_token: str,
) -> tuple[Any, str]:
    cache_key = (ip, port, onvif_url, username, password)
    with _PTZ_CACHE_LOCK:
        cached = _PTZ_CACHE.get(cache_key)
        if cached is not None:
            _, ptz_svc, default_token = cached
            return ptz_svc, profile_token or default_token

    cam = _create_onvif_camera(ip, port, username, password, onvif_url)
    ptz_svc = cam.create_ptz_service()
    default_token = profile_token
    if not default_token:
        media_svc = cam.create_media_service()
        profiles = media_svc.GetProfiles() or []
        if profiles:
            default_token = str(_attr_or_key(profiles[0], "token") or "")

    with _PTZ_CACHE_LOCK:
        _PTZ_CACHE[cache_key] = (cam, ptz_svc, default_token)
    return ptz_svc, profile_token or default_token


def _ptz_move_sync(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
    profile_token: str,
    direction: str,
    speed: float,
) -> None:
    if direction not in _DIRECTION_VECTORS:
        raise ValueError(f"Desteklenmeyen PTZ yönü: {direction}")
    clamped = max(0.1, min(1.0, float(speed)))
    px, py, pz = _DIRECTION_VECTORS[direction]
    ptz_svc, token = _get_ptz_service(
        ip, port, onvif_url, username, password, profile_token
    )
    if not token:
        raise RuntimeError("PTZ için geçerli ONVIF ProfileToken bulunamadı.")

    req = ptz_svc.create_type("ContinuousMove")
    req.ProfileToken = token
    req.Velocity = {
        "PanTilt": {"x": px * clamped, "y": py * clamped},
        "Zoom": {"x": pz * clamped},
    }
    ptz_svc.ContinuousMove(req)


def _ptz_stop_sync(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
    profile_token: str,
) -> None:
    ptz_svc, token = _get_ptz_service(
        ip, port, onvif_url, username, password, profile_token
    )
    if not token:
        raise RuntimeError("PTZ durdurma için geçerli ONVIF ProfileToken bulunamadı.")
    ptz_svc.Stop({"ProfileToken": token, "PanTilt": True, "Zoom": True})


async def ptz_move(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
    profile_token: str,
    direction: str,
    speed: float = 0.5,
) -> None:
    """Issue an ONVIF ContinuousMove command in a worker thread."""
    await asyncio.to_thread(
        _ptz_move_sync,
        ip,
        port,
        onvif_url,
        username,
        password,
        profile_token,
        direction,
        speed,
    )


async def ptz_stop(
    ip: str,
    port: int,
    onvif_url: str,
    username: str,
    password: str,
    profile_token: str,
) -> None:
    """Issue an ONVIF PTZ Stop command in a worker thread."""
    await asyncio.to_thread(
        _ptz_stop_sync,
        ip,
        port,
        onvif_url,
        username,
        password,
        profile_token,
    )


def cleanup_ptz_cache() -> None:
    """Clear cached ONVIF camera sessions on shutdown."""
    with _PTZ_CACHE_LOCK:
        _PTZ_CACHE.clear()
