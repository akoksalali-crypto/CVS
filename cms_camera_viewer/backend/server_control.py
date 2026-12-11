"""CMS Camera Viewer lifecycle, single-instance lock, desktop window control, and autostart."""

from __future__ import annotations

import base64
import ctypes
import logging
import os
import signal
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

log = logging.getLogger("cms.server")

APP_NAME = "CMS Camera Viewer"
APP_VERSION = "1.0.0"
DEFAULT_PORT = 8765
DESKTOP_WINDOW_TITLE = "CMS Camera Viewer"

WM_APP_FORCE_CLOSE = 0x8000 + 101
WM_APP_SHOW_WINDOW = 0x8000 + 102

AUTOSTART_REG_PATH = r"Software\Microsoft\Windows\CurrentVersion\Run"
AUTOSTART_VALUE_NAME = "CMSCameraViewerBackend"

BASE_DIR = Path(__file__).resolve().parent
PROJECT_ROOT = BASE_DIR.parent

_instance_mutex_lock = threading.Lock()
_instance_mutex_handle: int = 0
_uvicorn_server: Any = None


def _is_local_port_in_use(port: int) -> bool:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.settimeout(0.3)
            return s.connect_ex(("127.0.0.1", int(port))) == 0
    except OSError:
        return False


def acquire_single_instance_lock(
    port: int | None = None, wait_seconds: float = 0.0
) -> bool:
    """Ensure only one CMS backend instance runs per port using a Win32 Named Mutex."""
    eff_port = int(port or os.environ.get("CMS_BACKEND_PORT", DEFAULT_PORT))
    deadline = time.monotonic() + max(0.0, float(wait_seconds))

    if not sys.platform.startswith("win"):
        while _is_local_port_in_use(eff_port):
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.25)
        return True

    global _instance_mutex_handle
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateMutexW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_wchar_p]
    kernel32.CreateMutexW.restype = ctypes.c_void_p
    kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
    kernel32.CloseHandle.restype = ctypes.c_int

    mutex_name = f"Local\\CMSCameraViewer_Backend_Port{eff_port}"
    ERROR_ALREADY_EXISTS = 183

    while True:
        with _instance_mutex_lock:
            if _instance_mutex_handle:
                return True
            ctypes.set_last_error(0)
            handle = kernel32.CreateMutexW(None, 1, mutex_name)
            err = ctypes.get_last_error()
            if handle and err != ERROR_ALREADY_EXISTS:
                if (
                    wait_seconds > 0
                    and _is_local_port_in_use(eff_port)
                    and time.monotonic() < deadline
                ):
                    kernel32.CloseHandle(handle)
                else:
                    _instance_mutex_handle = int(handle)
                    return True
            elif handle:
                kernel32.CloseHandle(handle)
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.25)


def release_single_instance_lock() -> None:
    """Release the Win32 Named Mutex single-instance lock."""
    global _instance_mutex_handle
    with _instance_mutex_lock:
        handle = _instance_mutex_handle
        _instance_mutex_handle = 0
    if handle and sys.platform.startswith("win"):
        try:
            ctypes.windll.kernel32.CloseHandle(ctypes.c_void_p(handle))
        except Exception:  # noqa: BLE001
            pass


def bind_uvicorn_server(server: Any) -> None:
    """Register the active uvicorn.Server instance for graceful shutdown/restart."""
    global _uvicorn_server
    _uvicorn_server = server


def find_desktop_app_exe() -> Path | None:
    """Locate the compiled Windows Flutter executable (Release first, then Debug)."""
    candidates = [
        PROJECT_ROOT / "cms_camera_viewer.exe",
        PROJECT_ROOT
        / "frontend"
        / "build"
        / "windows"
        / "x64"
        / "runner"
        / "Release"
        / "cms_camera_viewer.exe",
        PROJECT_ROOT
        / "frontend"
        / "build"
        / "windows"
        / "x64"
        / "runner"
        / "Debug"
        / "cms_camera_viewer.exe",
    ]
    for path in candidates:
        try:
            if path.is_file():
                return path
        except OSError:
            continue
    return None


def find_desktop_hwnd() -> int:
    """Return the HWND of the running CMS Camera Viewer Flutter window, or 0."""
    if not sys.platform.startswith("win"):
        return 0
    try:
        hwnd = ctypes.windll.user32.FindWindowW(None, DESKTOP_WINDOW_TITLE)
        return int(hwnd or 0)
    except Exception:  # noqa: BLE001
        return 0


def show_or_launch_desktop_app() -> bool:
    """Show/restore the hidden desktop window, or launch the exe if not running."""
    hwnd = find_desktop_hwnd()
    if hwnd and sys.platform.startswith("win"):
        try:
            user32 = ctypes.windll.user32
            user32.PostMessageW(hwnd, WM_APP_SHOW_WINDOW, 0, 0)
            user32.ShowWindow(hwnd, 5)  # SW_SHOW
            user32.ShowWindow(hwnd, 9)  # SW_RESTORE
            user32.SetForegroundWindow(hwnd)
            return True
        except Exception as exc:  # noqa: BLE001
            log.warning("Mevcut pencere öne getirilemedi: %s", exc)

    exe = find_desktop_app_exe()
    if exe is not None:
        try:
            env = os.environ.copy()
            env["CMS_BACKEND_DIR"] = str(BASE_DIR)
            subprocess.Popen(
                [str(exe)],
                cwd=str(exe.parent),
                env=env,
                close_fds=True,
            )
            return True
        except Exception as exc:  # noqa: BLE001
            log.warning("Masaüstü uygulaması başlatılamadı (%s): %s", exe, exc)
    return False


def close_desktop_app_gracefully(wait_seconds: float = 2.5) -> None:
    """Request the Flutter window to flush state and close cleanly."""
    if not sys.platform.startswith("win"):
        return
    hwnd = find_desktop_hwnd()
    if not hwnd:
        return
    user32 = ctypes.windll.user32
    try:
        user32.PostMessageW(hwnd, WM_APP_FORCE_CLOSE, 0, 0)
    except Exception:  # noqa: BLE001
        return
    deadline = time.monotonic() + max(0.2, float(wait_seconds))
    while time.monotonic() < deadline:
        if not user32.IsWindow(hwnd):
            break
        time.sleep(0.1)


def _python_gui_exe() -> str:
    py = Path(sys.executable)
    pyw = py.with_name("pythonw.exe")
    return str(pyw if pyw.is_file() else py)


def get_autostart_enabled() -> bool:
    """Return True if HKCU Run autostart entry for CMS Camera Viewer exists."""
    if not sys.platform.startswith("win"):
        return False
    import winreg

    try:
        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER, AUTOSTART_REG_PATH, 0, winreg.KEY_READ
        ) as key:
            val, _ = winreg.QueryValueEx(key, AUTOSTART_VALUE_NAME)
            return bool(str(val).strip())
    except FileNotFoundError:
        return False
    except OSError:
        return False


def set_autostart_enabled(enabled: bool) -> bool:
    """Enable or disable silent Windows startup (--tray-only) via HKCU Run."""
    if not sys.platform.startswith("win"):
        return False
    import winreg

    try:
        with winreg.CreateKeyEx(
            winreg.HKEY_CURRENT_USER,
            AUTOSTART_REG_PATH,
            0,
            winreg.KEY_SET_VALUE,
        ) as key:
            if enabled:
                cmd = f'"{_python_gui_exe()}" "{BASE_DIR / "main.py"}" --tray-only'
                winreg.SetValueEx(key, AUTOSTART_VALUE_NAME, 0, winreg.REG_SZ, cmd)
            else:
                try:
                    winreg.DeleteValue(key, AUTOSTART_VALUE_NAME)
                except FileNotFoundError:
                    pass
        return True
    except OSError as exc:
        log.warning("Windows başlangıç ayarı güncellenemedi: %s", exc)
        return False


def trigger_shutdown(delay: float = 0.25) -> None:
    """Schedule graceful uvicorn shutdown."""

    def _stop() -> None:
        log.info("CMS Camera Viewer arka plan servisi kapatılıyor...")
        if _uvicorn_server is not None:
            _uvicorn_server.should_exit = True
        else:
            os.kill(os.getpid(), signal.SIGINT)

    t = threading.Timer(delay, _stop)
    t.daemon = True
    t.start()


def _build_windows_restart_argv(
    target_exe: str, target_args: list[str], workdir: str, wait_seconds: int = 1
) -> list[str]:
    ps_exe = target_exe.replace("'", "''")
    ps_wd = workdir.replace("'", "''")
    ps_args = ", ".join("'" + a.replace("'", "''") + "'" for a in target_args)
    arg_clause = f"-ArgumentList @({ps_args}) " if ps_args else ""
    script = (
        f"Start-Sleep -Seconds {max(1, int(wait_seconds))}; "
        f"Start-Process -FilePath '{ps_exe}' {arg_clause}"
        f"-WorkingDirectory '{ps_wd}' -WindowStyle Hidden"
    )
    encoded = base64.b64encode(script.encode("utf-16-le")).decode("ascii")
    return [
        "powershell.exe",
        "-NoProfile",
        "-WindowStyle",
        "Hidden",
        "-EncodedCommand",
        encoded,
    ]


def trigger_restart(delay: float = 0.35) -> None:
    """Spawn a fresh console-free backend process waiting for lock, then exit."""
    target_exe = _python_gui_exe()
    target_args = [str(BASE_DIR / "main.py"), "--wait-lock"]
    workdir = str(BASE_DIR)

    def _spawn_and_exit() -> None:
        log.info("CMS Camera Viewer servisi yeniden başlatılıyor...")
        if sys.platform.startswith("win"):
            argv = _build_windows_restart_argv(
                target_exe, target_args, workdir, wait_seconds=1
            )
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0) | getattr(
                subprocess, "CREATE_NEW_PROCESS_GROUP", 0
            )
            subprocess.Popen(
                argv,
                cwd=workdir,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=flags,
                close_fds=True,
            )
        else:
            subprocess.Popen(
                [target_exe, *target_args],
                cwd=workdir,
                start_new_session=True,
                close_fds=True,
            )

        if _uvicorn_server is not None:
            _uvicorn_server.should_exit = True
        else:
            os.kill(os.getpid(), signal.SIGINT)

    t = threading.Timer(delay, _spawn_and_exit)
    t.daemon = True
    t.start()
