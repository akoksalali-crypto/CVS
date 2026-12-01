"""Local SQLite persistence layer for devices, channels, and grid layouts."""

from __future__ import annotations

import json
import os
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timezone
from typing import Any, Iterator, Optional


def get_db_path() -> str:
    """Return the active SQLite database file path."""
    return os.environ.get(
        "CMS_DB_PATH",
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "cms_data.db"),
    )


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


@contextmanager
def get_connection() -> Iterator[sqlite3.Connection]:
    """Open a configured SQLite connection with foreign keys and WAL mode."""
    conn = sqlite3.connect(get_db_path(), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    try:
        conn.execute("PRAGMA foreign_keys = ON;")
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db() -> None:
    """Initialize SQLite schema and WAL mode if tables do not exist."""
    db_dir = os.path.dirname(os.path.abspath(get_db_path()))
    if db_dir:
        os.makedirs(db_dir, exist_ok=True)
    with get_connection() as conn:
        conn.execute("PRAGMA journal_mode = WAL;")
        conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS devices (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                ip TEXT NOT NULL,
                port INTEGER NOT NULL DEFAULT 80,
                onvif_url TEXT NOT NULL DEFAULT '',
                username TEXT NOT NULL DEFAULT '',
                password TEXT NOT NULL DEFAULT '',
                device_type TEXT NOT NULL DEFAULT 'camera'
                    CHECK (device_type IN ('nvr', 'camera')),
                manufacturer TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL DEFAULT '',
                status TEXT NOT NULL DEFAULT 'unknown'
                    CHECK (status IN ('online', 'offline', 'unknown')),
                created_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS channels (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                device_id INTEGER NOT NULL,
                channel_index INTEGER NOT NULL DEFAULT 1,
                name TEXT NOT NULL,
                profile_token_main TEXT NOT NULL DEFAULT '',
                profile_token_sub TEXT NOT NULL DEFAULT '',
                main_stream_url TEXT NOT NULL DEFAULT '',
                sub_stream_url TEXT NOT NULL DEFAULT '',
                resolution_main TEXT NOT NULL DEFAULT '',
                resolution_sub TEXT NOT NULL DEFAULT '',
                ptz_supported INTEGER NOT NULL DEFAULT 0,
                enabled INTEGER NOT NULL DEFAULT 1,
                FOREIGN KEY (device_id) REFERENCES devices(id) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS layouts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                grid_size INTEGER NOT NULL DEFAULT 4,
                cells_json TEXT NOT NULL DEFAULT '[]',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS app_state (
                key TEXT PRIMARY KEY,
                value_json TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            """
        )


def _row_to_channel(row: sqlite3.Row) -> dict[str, Any]:
    data = dict(row)
    data["ptz_supported"] = bool(data.get("ptz_supported", 0))
    data["enabled"] = bool(data.get("enabled", 1))
    return data


def _row_to_layout(row: sqlite3.Row) -> dict[str, Any]:
    data = dict(row)
    try:
        data["cells"] = json.loads(data.pop("cells_json", "[]") or "[]")
    except json.JSONDecodeError:
        data["cells"] = []
    return data


def list_devices_with_channels() -> list[dict[str, Any]]:
    """Return all registered devices along with their child channels."""
    with get_connection() as conn:
        device_rows = conn.execute(
            "SELECT * FROM devices ORDER BY device_type DESC, name COLLATE NOCASE ASC, id ASC"
        ).fetchall()
        channel_rows = conn.execute(
            "SELECT * FROM channels ORDER BY device_id ASC, channel_index ASC, id ASC"
        ).fetchall()

    channels_by_device: dict[int, list[dict[str, Any]]] = {}
    for ch in channel_rows:
        item = _row_to_channel(ch)
        channels_by_device.setdefault(item["device_id"], []).append(item)

    devices: list[dict[str, Any]] = []
    for dev in device_rows:
        item = dict(dev)
        item["channels"] = channels_by_device.get(item["id"], [])
        devices.append(item)
    return devices


def get_device(device_id: int) -> Optional[dict[str, Any]]:
    """Return a single device with its channels, or None if missing."""
    with get_connection() as conn:
        dev_row = conn.execute(
            "SELECT * FROM devices WHERE id = ?", (device_id,)
        ).fetchone()
        if not dev_row:
            return None
        ch_rows = conn.execute(
            "SELECT * FROM channels WHERE device_id = ? ORDER BY channel_index ASC, id ASC",
            (device_id,),
        ).fetchall()
    result = dict(dev_row)
    result["channels"] = [_row_to_channel(r) for r in ch_rows]
    return result


def create_device_with_channels(
    device_data: dict[str, Any],
    channels_data: list[dict[str, Any]],
) -> dict[str, Any]:
    """Insert a new device and its channels atomically."""
    now = _utc_now()
    device_type = device_data.get("device_type", "camera")
    if device_type not in ("nvr", "camera"):
        device_type = "camera"
    status = device_data.get("status", "unknown")
    if status not in ("online", "offline", "unknown"):
        status = "unknown"

    with get_connection() as conn:
        cur = conn.execute(
            """
            INSERT INTO devices (
                name, ip, port, onvif_url, username, password,
                device_type, manufacturer, model, status, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                device_data["name"],
                device_data["ip"],
                int(device_data.get("port", 80)),
                device_data.get("onvif_url", ""),
                device_data.get("username", ""),
                device_data.get("password", ""),
                device_type,
                device_data.get("manufacturer", ""),
                device_data.get("model", ""),
                status,
                now,
            ),
        )
        device_id = int(cur.lastrowid)

        for idx, ch in enumerate(channels_data, start=1):
            conn.execute(
                """
                INSERT INTO channels (
                    device_id, channel_index, name,
                    profile_token_main, profile_token_sub,
                    main_stream_url, sub_stream_url,
                    resolution_main, resolution_sub,
                    ptz_supported, enabled
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    device_id,
                    int(ch.get("channel_index", idx)),
                    ch.get("name") or f"Kanal {idx}",
                    ch.get("profile_token_main", ""),
                    ch.get("profile_token_sub", ""),
                    ch.get("main_stream_url", ""),
                    ch.get("sub_stream_url", ""),
                    ch.get("resolution_main", ""),
                    ch.get("resolution_sub", ""),
                    1 if ch.get("ptz_supported", False) else 0,
                    1 if ch.get("enabled", True) else 0,
                ),
            )

    created = get_device(device_id)
    assert created is not None
    return created


def update_device(device_id: int, updates: dict[str, Any]) -> Optional[dict[str, Any]]:
    """Update mutable fields of a device."""
    allowed = {
        "name",
        "ip",
        "port",
        "onvif_url",
        "username",
        "password",
        "device_type",
        "manufacturer",
        "model",
        "status",
    }
    fields = {k: v for k, v in updates.items() if k in allowed and v is not None}
    if not fields:
        return get_device(device_id)

    set_clause = ", ".join(f"{col} = ?" for col in fields)
    values = list(fields.values()) + [device_id]
    with get_connection() as conn:
        cur = conn.execute(
            f"UPDATE devices SET {set_clause} WHERE id = ?",
            values,
        )
        if cur.rowcount == 0:
            return None
    return get_device(device_id)


def delete_device(device_id: int) -> bool:
    """Delete a device (cascading to channels)."""
    with get_connection() as conn:
        cur = conn.execute("DELETE FROM devices WHERE id = ?", (device_id,))
        return cur.rowcount > 0


def list_channels() -> list[dict[str, Any]]:
    """Return all channels across all devices."""
    with get_connection() as conn:
        rows = conn.execute(
            "SELECT * FROM channels ORDER BY device_id ASC, channel_index ASC, id ASC"
        ).fetchall()
    return [_row_to_channel(r) for r in rows]


def get_channel_with_device(channel_id: int) -> Optional[dict[str, Any]]:
    """Return channel info merged with its parent device connection metadata."""
    with get_connection() as conn:
        row = conn.execute(
            """
            SELECT
                c.*,
                d.ip AS device_ip,
                d.port AS device_port,
                d.onvif_url AS device_onvif_url,
                d.username AS device_username,
                d.password AS device_password,
                d.name AS device_name,
                d.device_type AS device_type
            FROM channels c
            JOIN devices d ON d.id = c.device_id
            WHERE c.id = ?
            """,
            (channel_id,),
        ).fetchone()
    if not row:
        return None
    return _row_to_channel(row)


def update_channel(channel_id: int, updates: dict[str, Any]) -> Optional[dict[str, Any]]:
    """Update mutable channel properties."""
    allowed = {
        "channel_index",
        "name",
        "profile_token_main",
        "profile_token_sub",
        "main_stream_url",
        "sub_stream_url",
        "resolution_main",
        "resolution_sub",
        "ptz_supported",
        "enabled",
    }
    fields: dict[str, Any] = {}
    for key, value in updates.items():
        if key not in allowed or value is None:
            continue
        if key in ("ptz_supported", "enabled"):
            fields[key] = 1 if value else 0
        else:
            fields[key] = value

    if not fields:
        with get_connection() as conn:
            row = conn.execute(
                "SELECT * FROM channels WHERE id = ?", (channel_id,)
            ).fetchone()
        return _row_to_channel(row) if row else None

    set_clause = ", ".join(f"{col} = ?" for col in fields)
    values = list(fields.values()) + [channel_id]
    with get_connection() as conn:
        cur = conn.execute(
            f"UPDATE channels SET {set_clause} WHERE id = ?",
            values,
        )
        if cur.rowcount == 0:
            return None
        row = conn.execute(
            "SELECT * FROM channels WHERE id = ?", (channel_id,)
        ).fetchone()
    return _row_to_channel(row) if row else None


def delete_channel(channel_id: int) -> bool:
    """Delete a single channel."""
    with get_connection() as conn:
        cur = conn.execute("DELETE FROM channels WHERE id = ?", (channel_id,))
        return cur.rowcount > 0


def list_layouts() -> list[dict[str, Any]]:
    """Return all saved layout presets."""
    with get_connection() as conn:
        rows = conn.execute(
            "SELECT * FROM layouts ORDER BY updated_at DESC, id DESC"
        ).fetchall()
    return [_row_to_layout(r) for r in rows]


def upsert_layout(
    name: str, grid_size: int, cells: list[dict[str, Any]]
) -> dict[str, Any]:
    """Create a layout preset or replace an existing preset with the same name."""
    now = _utc_now()
    cells_json = json.dumps(cells)
    with get_connection() as conn:
        existing = conn.execute(
            "SELECT id FROM layouts WHERE name = ?", (name,)
        ).fetchone()
        if existing:
            layout_id = int(existing["id"])
            conn.execute(
                """
                UPDATE layouts
                SET grid_size = ?, cells_json = ?, updated_at = ?
                WHERE id = ?
                """,
                (grid_size, cells_json, now, layout_id),
            )
        else:
            cur = conn.execute(
                """
                INSERT INTO layouts (name, grid_size, cells_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?)
                """,
                (name, grid_size, cells_json, now, now),
            )
            layout_id = int(cur.lastrowid)

        row = conn.execute(
            "SELECT * FROM layouts WHERE id = ?", (layout_id,)
        ).fetchone()
    assert row is not None
    return _row_to_layout(row)


def update_layout(
    layout_id: int, updates: dict[str, Any]
) -> Optional[dict[str, Any]]:
    """Update a layout preset by id."""
    now = _utc_now()
    fields: dict[str, Any] = {"updated_at": now}
    if updates.get("name") is not None:
        fields["name"] = updates["name"]
    if updates.get("grid_size") is not None:
        fields["grid_size"] = int(updates["grid_size"])
    if updates.get("cells") is not None:
        fields["cells_json"] = json.dumps(updates["cells"])

    set_clause = ", ".join(f"{col} = ?" for col in fields)
    values = list(fields.values()) + [layout_id]
    with get_connection() as conn:
        cur = conn.execute(
            f"UPDATE layouts SET {set_clause} WHERE id = ?",
            values,
        )
        if cur.rowcount == 0:
            return None
        row = conn.execute(
            "SELECT * FROM layouts WHERE id = ?", (layout_id,)
        ).fetchone()
    return _row_to_layout(row) if row else None


def delete_layout(layout_id: int) -> bool:
    """Delete a saved layout preset."""
    with get_connection() as conn:
        cur = conn.execute("DELETE FROM layouts WHERE id = ?", (layout_id,))
        return cur.rowcount > 0


_LAST_GRID_STATE_KEY = "last_grid_state"
_DEFAULT_GRID_SESSION: dict[str, Any] = {
    "grid_size": 2,
    "current_page": 0,
    "cells": [],
}


def get_grid_session() -> dict[str, Any]:
    """Return the persisted active grid session or safe defaults."""
    with get_connection() as conn:
        row = conn.execute(
            "SELECT value_json FROM app_state WHERE key = ?",
            (_LAST_GRID_STATE_KEY,),
        ).fetchone()
    if not row:
        return dict(_DEFAULT_GRID_SESSION)
    try:
        parsed = json.loads(row["value_json"] or "{}")
    except json.JSONDecodeError:
        return dict(_DEFAULT_GRID_SESSION)
    if not isinstance(parsed, dict):
        return dict(_DEFAULT_GRID_SESSION)

    grid_size = parsed.get("grid_size", 2)
    if grid_size not in (1, 2, 3, 4, 6, 8):
        grid_size = 2
    current_page = parsed.get("current_page", 0)
    if not isinstance(current_page, int) or current_page < 0:
        current_page = 0
    cells = parsed.get("cells", [])
    if not isinstance(cells, list):
        cells = []
    return {
        "grid_size": grid_size,
        "current_page": current_page,
        "cells": cells,
    }


def save_grid_session(
    grid_size: int, current_page: int, cells: list[dict[str, Any]]
) -> dict[str, Any]:
    """Persist the active grid workspace so cameras reopen automatically on restart."""
    now = _utc_now()
    payload = {
        "grid_size": int(grid_size),
        "current_page": max(0, int(current_page)),
        "cells": cells,
    }
    value_json = json.dumps(payload)
    with get_connection() as conn:
        conn.execute(
            """
            INSERT INTO app_state (key, value_json, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET
                value_json = excluded.value_json,
                updated_at = excluded.updated_at
            """,
            (_LAST_GRID_STATE_KEY, value_json, now),
        )
    return payload

