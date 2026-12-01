"""FastAPI local microservice entrypoint for CMS Camera Viewer."""

from __future__ import annotations

import os
from contextlib import asynccontextmanager
from typing import Any, Literal, Optional

import uvicorn
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

import database
import discovery
import onvif_manager


@asynccontextmanager
async def lifespan(_: FastAPI):
    """Initialize SQLite on startup and release cached ONVIF sessions on shutdown."""
    database.init_db()
    yield
    onvif_manager.cleanup_ptz_cache()


app = FastAPI(
    title="CMS Camera Viewer Local API",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class DiscoverRequest(BaseModel):
    subnet: str = ""
    enable_onvif: bool = True
    enable_port_scan: bool = True
    timeout: float = Field(default=3.0, ge=0.5, le=15.0)
    ports: list[int] = Field(default_factory=lambda: [554, 80, 8000, 37777])


class ProbeChannelsRequest(BaseModel):
    ip: str
    port: int = 80
    onvif_url: str = ""
    username: str = ""
    password: str = ""
    rtsp_port: int = 554
    max_channels: int = Field(default=32, ge=1, le=64)


class ChannelIn(BaseModel):
    channel_index: int = 1
    name: str = "Kanal 1"
    profile_token_main: str = ""
    profile_token_sub: str = ""
    main_stream_url: str = ""
    sub_stream_url: str = ""
    resolution_main: str = ""
    resolution_sub: str = ""
    ptz_supported: bool = False
    enabled: bool = True


class DeviceCreateRequest(BaseModel):
    name: str
    ip: str
    port: int = 80
    onvif_url: str = ""
    username: str = ""
    password: str = ""
    device_type: Literal["nvr", "camera"] = "camera"
    manufacturer: str = ""
    model: str = ""
    status: Literal["online", "offline", "unknown"] = "online"
    channels: list[ChannelIn] = Field(default_factory=list)


class DeviceUpdateRequest(BaseModel):
    name: Optional[str] = None
    ip: Optional[str] = None
    port: Optional[int] = None
    onvif_url: Optional[str] = None
    username: Optional[str] = None
    password: Optional[str] = None
    device_type: Optional[Literal["nvr", "camera"]] = None
    manufacturer: Optional[str] = None
    model: Optional[str] = None
    status: Optional[Literal["online", "offline", "unknown"]] = None


class ChannelUpdateRequest(BaseModel):
    channel_index: Optional[int] = None
    name: Optional[str] = None
    profile_token_main: Optional[str] = None
    profile_token_sub: Optional[str] = None
    main_stream_url: Optional[str] = None
    sub_stream_url: Optional[str] = None
    resolution_main: Optional[str] = None
    resolution_sub: Optional[str] = None
    ptz_supported: Optional[bool] = None
    enabled: Optional[bool] = None


class LayoutCellItem(BaseModel):
    slot: int
    channel_id: int


class LayoutCreateRequest(BaseModel):
    name: str
    grid_size: int = Field(default=2)
    cells: list[LayoutCellItem] = Field(default_factory=list)


class LayoutUpdateRequest(BaseModel):
    name: Optional[str] = None
    grid_size: Optional[int] = None
    cells: Optional[list[LayoutCellItem]] = None


class GridSessionRequest(BaseModel):
    grid_size: int = Field(default=2)
    current_page: int = Field(default=0, ge=0)
    cells: list[LayoutCellItem] = Field(default_factory=list)


class PtzMoveRequest(BaseModel):
    channel_id: int
    direction: Literal[
        "up",
        "down",
        "left",
        "right",
        "up_left",
        "up_right",
        "down_left",
        "down_right",
        "zoom_in",
        "zoom_out",
    ]
    speed: float = Field(default=0.5, ge=0.1, le=1.0)


class PtzStopRequest(BaseModel):
    channel_id: int


@app.get("/api/health")
def health_check() -> dict[str, Any]:
    """Liveness check used by the Flutter desktop launcher."""
    return {
        "status": "ok",
        "db_path": database.get_db_path(),
        "wsdl_ready": onvif_manager._find_wsdl_dir() is not None,
    }


@app.get("/api/network/interfaces")
def network_interfaces() -> dict[str, Any]:
    """List active LAN and Tailscale IPv4 subnets on this machine."""
    return {"interfaces": discovery.get_local_network_interfaces()}


@app.post("/api/discover")
async def discover_devices(req: DiscoverRequest) -> dict[str, Any]:
    """Discover ONVIF devices and fallback RTSP/HTTP hosts on local & Tailscale networks."""
    try:
        items = await discovery.run_discovery(
            subnet=req.subnet,
            enable_onvif=req.enable_onvif,
            enable_port_scan=req.enable_port_scan,
            timeout=req.timeout,
            ports=req.ports,
        )
        return {"devices": items}
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Keşif hatası: {exc}") from exc


@app.post("/api/devices/probe-channels")
async def probe_channels(req: ProbeChannelsRequest) -> dict[str, Any]:
    """Connect to an NVR or IP camera and extract all active channel stream URIs."""
    try:
        return await onvif_manager.probe_device_channels(
            ip=req.ip,
            port=req.port,
            onvif_url=req.onvif_url,
            username=req.username,
            password=req.password,
            rtsp_port=req.rtsp_port,
            max_channels=req.max_channels,
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/devices")
def get_devices() -> dict[str, Any]:
    """Return all registered NVRs and cameras with their channels."""
    return {"devices": database.list_devices_with_channels()}


@app.post("/api/devices", status_code=201)
def create_device(req: DeviceCreateRequest) -> dict[str, Any]:
    """Persist a new NVR or IP camera and its channels."""
    payload = req.model_dump()
    channels = payload.pop("channels", [])
    created = database.create_device_with_channels(payload, channels)
    return {"device": created}


@app.put("/api/devices/{device_id}")
def update_device(device_id: int, req: DeviceUpdateRequest) -> dict[str, Any]:
    """Update device metadata or credentials."""
    updated = database.update_device(device_id, req.model_dump())
    if not updated:
        raise HTTPException(status_code=404, detail="Cihaz bulunamadı")
    return {"device": updated}


@app.delete("/api/devices/{device_id}")
def delete_device(device_id: int) -> dict[str, Any]:
    """Remove a device and all of its child channels."""
    if not database.delete_device(device_id):
        raise HTTPException(status_code=404, detail="Cihaz bulunamadı")
    return {"deleted": True}


@app.get("/api/channels")
def get_channels() -> dict[str, Any]:
    """List all channels across registered devices."""
    return {"channels": database.list_channels()}


@app.put("/api/channels/{channel_id}")
def update_channel(channel_id: int, req: ChannelUpdateRequest) -> dict[str, Any]:
    """Update a channel's stream URLs, name, or enabled flag."""
    updated = database.update_channel(channel_id, req.model_dump())
    if not updated:
        raise HTTPException(status_code=404, detail="Kanal bulunamadı")
    return {"channel": updated}


@app.delete("/api/channels/{channel_id}")
def delete_channel(channel_id: int) -> dict[str, Any]:
    """Delete a single channel."""
    if not database.delete_channel(channel_id):
        raise HTTPException(status_code=404, detail="Kanal bulunamadı")
    return {"deleted": True}


@app.get("/api/layouts")
def get_layouts() -> dict[str, Any]:
    """Return all saved grid layout presets."""
    return {"layouts": database.list_layouts()}


@app.post("/api/layouts", status_code=201)
def save_layout(req: LayoutCreateRequest) -> dict[str, Any]:
    """Create or overwrite a named layout preset."""
    if req.grid_size not in (1, 2, 3, 4, 6, 8):
        raise HTTPException(
            status_code=400, detail="Desteklenen matris boyutları: 1, 2, 3, 4, 6, 8"
        )
    cells = [c.model_dump() for c in req.cells]
    saved = database.upsert_layout(req.name.strip(), req.grid_size, cells)
    return {"layout": saved}


@app.put("/api/layouts/{layout_id}")
def update_layout(layout_id: int, req: LayoutUpdateRequest) -> dict[str, Any]:
    """Update an existing layout preset."""
    updates = req.model_dump()
    if updates.get("grid_size") is not None and updates["grid_size"] not in (
        1,
        2,
        3,
        4,
        6,
        8,
    ):
        raise HTTPException(
            status_code=400, detail="Desteklenen matris boyutları: 1, 2, 3, 4, 6, 8"
        )
    updated = database.update_layout(layout_id, updates)
    if not updated:
        raise HTTPException(status_code=404, detail="Görünüm düzeni bulunamadı")
    return {"layout": updated}


@app.delete("/api/layouts/{layout_id}")
def delete_layout(layout_id: int) -> dict[str, Any]:
    """Delete a saved layout preset."""
    if not database.delete_layout(layout_id):
        raise HTTPException(status_code=404, detail="Görünüm düzeni bulunamadı")
    return {"deleted": True}


@app.get("/api/session/grid")
def get_grid_session() -> dict[str, Any]:
    """Return the last active grid camera assignments and matrix size."""
    return database.get_grid_session()


@app.put("/api/session/grid")
def save_grid_session(req: GridSessionRequest) -> dict[str, Any]:
    """Persist the active grid camera assignments and matrix size."""
    if req.grid_size not in (1, 2, 3, 4, 6, 8):
        raise HTTPException(
            status_code=400, detail="Desteklenen matris boyutları: 1, 2, 3, 4, 6, 8"
        )
    cells = [c.model_dump() for c in req.cells]
    return database.save_grid_session(req.grid_size, req.current_page, cells)


@app.post("/api/ptz/move")
async def ptz_move(req: PtzMoveRequest) -> dict[str, Any]:
    """Send ONVIF ContinuousMove to the selected channel."""
    ch = database.get_channel_with_device(req.channel_id)
    if not ch:
        raise HTTPException(status_code=404, detail="Kanal bulunamadı")
    if not ch.get("ptz_supported"):
        raise HTTPException(
            status_code=400, detail="Bu kanal ONVIF PTZ kontrolünü desteklemiyor"
        )
    token = ch.get("profile_token_main") or ch.get("profile_token_sub") or ""
    try:
        await onvif_manager.ptz_move(
            ip=ch["device_ip"],
            port=int(ch["device_port"]),
            onvif_url=ch.get("device_onvif_url", ""),
            username=ch.get("device_username", ""),
            password=ch.get("device_password", ""),
            profile_token=token,
            direction=req.direction,
            speed=req.speed,
        )
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"PTZ hareket hatası: {exc}") from exc


@app.post("/api/ptz/stop")
async def ptz_stop(req: PtzStopRequest) -> dict[str, Any]:
    """Stop ongoing ONVIF PTZ movement on the selected channel."""
    ch = database.get_channel_with_device(req.channel_id)
    if not ch:
        raise HTTPException(status_code=404, detail="Kanal bulunamadı")
    token = ch.get("profile_token_main") or ch.get("profile_token_sub") or ""
    try:
        await onvif_manager.ptz_stop(
            ip=ch["device_ip"],
            port=int(ch["device_port"]),
            onvif_url=ch.get("device_onvif_url", ""),
            username=ch.get("device_username", ""),
            password=ch.get("device_password", ""),
            profile_token=token,
        )
        return {"ok": True}
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"PTZ durdurma hatası: {exc}") from exc


if __name__ == "__main__":
    port = int(os.environ.get("CMS_BACKEND_PORT", "8765"))
    uvicorn.run(app, host="127.0.0.1", port=port, log_level="info")
