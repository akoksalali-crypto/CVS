"""CMS Camera Viewer — Windows System Tray icon (pure Win32 ctypes Shell_NotifyIconW)."""

from __future__ import annotations

import atexit
import ctypes
import logging
import os
import sys
import threading
import uuid
from pathlib import Path
from typing import Any, Callable

import server_control

log = logging.getLogger("cms.tray")

CMD_HEADER = 1001
CMD_STATUS = 1002
CMD_OPEN_APP = 1003
CMD_OPEN_SNAPSHOTS = 1004
CMD_TOGGLE_AUTOSTART = 1005
CMD_RESTART = 1006
CMD_STOP = 1007


def find_tray_icon_file(sleep: bool = False) -> Path | None:
    """Locate the bespoke CMS tray icon (.ico) for active or sleep state."""
    primary_name = "cms_tray_sleep.ico" if sleep else "cms_tray_active.ico"
    candidates = [
        server_control.BASE_DIR / primary_name,
        server_control.BASE_DIR / "cms_tray_active.ico",
        server_control.PROJECT_ROOT
        / "frontend"
        / "windows"
        / "runner"
        / "resources"
        / "app_icon.ico",
        server_control.BASE_DIR / "app_icon.ico",
    ]
    for path in candidates:
        try:
            if path.is_file():
                return path
        except OSError:
            continue
    return None


def _snapshots_dir() -> Path:
    docs = Path(os.path.expanduser("~")) / "Documents" / "CMS_Snapshots"
    return docs


if sys.platform.startswith("win"):
    from ctypes import wintypes

    user32 = ctypes.windll.user32
    shell32 = ctypes.windll.shell32
    kernel32 = ctypes.windll.kernel32

    LRESULT = ctypes.c_ssize_t
    HCURSOR = wintypes.HANDLE
    HBRUSH = wintypes.HANDLE
    HMENU = wintypes.HANDLE

    WNDPROC = ctypes.WINFUNCTYPE(
        LRESULT, wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM
    )

    WM_NULL = 0x0000
    WM_DESTROY = 0x0002
    WM_CLOSE = 0x0010
    WM_TIMER = 0x0113
    WM_LBUTTONDBLCLK = 0x0203
    WM_RBUTTONUP = 0x0205
    WM_USER = 0x0400
    WM_TRAYICON = WM_USER + 20
    WM_TRAY_REFRESH = WM_USER + 21

    NIM_ADD = 0x00000000
    NIM_MODIFY = 0x00000001
    NIM_DELETE = 0x00000002

    NIF_MESSAGE = 0x00000001
    NIF_ICON = 0x00000002
    NIF_TIP = 0x00000004
    NIF_INFO = 0x00000010
    NIF_GUID = 0x00000020

    NIIF_INFO = 0x00000001

    IMAGE_ICON = 1
    LR_LOADFROMFILE = 0x00000010
    LR_DEFAULTSIZE = 0x00000040
    IDI_APPLICATION = 32512

    MF_STRING = 0x00000000
    MF_GRAYED = 0x00000001
    MF_CHECKED = 0x00000008
    MF_SEPARATOR = 0x00000800

    TPM_RIGHTBUTTON = 0x0002
    TPM_NONOTIFY = 0x0080
    TPM_RETURNCMD = 0x0100

    MB_YESNO = 0x00000004
    MB_ICONQUESTION = 0x00000020
    MB_DEFBUTTON2 = 0x00000100
    MB_SETFOREGROUND = 0x00010000
    MB_TOPMOST = 0x00040000
    IDYES = 6

    class GUID(ctypes.Structure):
        _fields_ = [
            ("Data1", wintypes.DWORD),
            ("Data2", wintypes.WORD),
            ("Data3", wintypes.WORD),
            ("Data4", ctypes.c_ubyte * 8),
        ]

    class NOTIFYICONDATAW(ctypes.Structure):
        _fields_ = [
            ("cbSize", wintypes.DWORD),
            ("hWnd", wintypes.HWND),
            ("uID", wintypes.UINT),
            ("uFlags", wintypes.UINT),
            ("uCallbackMessage", wintypes.UINT),
            ("hIcon", wintypes.HICON),
            ("szTip", ctypes.c_wchar * 128),
            ("dwState", wintypes.DWORD),
            ("dwStateMask", wintypes.DWORD),
            ("szInfo", ctypes.c_wchar * 256),
            ("uTimeoutOrVersion", wintypes.UINT),
            ("szInfoTitle", ctypes.c_wchar * 64),
            ("dwInfoFlags", wintypes.DWORD),
            ("guidItem", GUID),
            ("hBalloonIcon", wintypes.HICON),
        ]

    class WNDCLASSEXW(ctypes.Structure):
        _fields_ = [
            ("cbSize", wintypes.UINT),
            ("style", wintypes.UINT),
            ("lpfnWndProc", WNDPROC),
            ("cbClsExtra", ctypes.c_int),
            ("cbWndExtra", ctypes.c_int),
            ("hInstance", wintypes.HINSTANCE),
            ("hIcon", wintypes.HICON),
            ("hCursor", HCURSOR),
            ("hbrBackground", HBRUSH),
            ("lpszMenuName", wintypes.LPCWSTR),
            ("lpszClassName", wintypes.LPCWSTR),
            ("hIconSm", wintypes.HICON),
        ]

    kernel32.GetModuleHandleW.argtypes = [wintypes.LPCWSTR]
    kernel32.GetModuleHandleW.restype = wintypes.HMODULE

    user32.RegisterClassExW.argtypes = [ctypes.POINTER(WNDCLASSEXW)]
    user32.RegisterClassExW.restype = wintypes.ATOM

    user32.UnregisterClassW.argtypes = [wintypes.LPCWSTR, wintypes.HINSTANCE]
    user32.UnregisterClassW.restype = wintypes.BOOL

    user32.CreateWindowExW.argtypes = [
        wintypes.DWORD,
        wintypes.LPCWSTR,
        wintypes.LPCWSTR,
        wintypes.DWORD,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_int,
        wintypes.HWND,
        HMENU,
        wintypes.HINSTANCE,
        wintypes.LPVOID,
    ]
    user32.CreateWindowExW.restype = wintypes.HWND

    user32.DestroyWindow.argtypes = [wintypes.HWND]
    user32.DestroyWindow.restype = wintypes.BOOL

    user32.DefWindowProcW.argtypes = [
        wintypes.HWND,
        wintypes.UINT,
        wintypes.WPARAM,
        wintypes.LPARAM,
    ]
    user32.DefWindowProcW.restype = LRESULT

    user32.PostMessageW.argtypes = [
        wintypes.HWND,
        wintypes.UINT,
        wintypes.WPARAM,
        wintypes.LPARAM,
    ]
    user32.PostMessageW.restype = wintypes.BOOL

    user32.PostQuitMessage.argtypes = [ctypes.c_int]
    user32.PostQuitMessage.restype = None

    user32.GetMessageW.argtypes = [
        ctypes.POINTER(wintypes.MSG),
        wintypes.HWND,
        wintypes.UINT,
        wintypes.UINT,
    ]
    user32.GetMessageW.restype = wintypes.BOOL

    user32.TranslateMessage.argtypes = [ctypes.POINTER(wintypes.MSG)]
    user32.TranslateMessage.restype = wintypes.BOOL

    user32.DispatchMessageW.argtypes = [ctypes.POINTER(wintypes.MSG)]
    user32.DispatchMessageW.restype = LRESULT

    user32.RegisterWindowMessageW.argtypes = [wintypes.LPCWSTR]
    user32.RegisterWindowMessageW.restype = wintypes.UINT

    user32.SetTimer.argtypes = [
        wintypes.HWND,
        ctypes.c_size_t,
        wintypes.UINT,
        wintypes.LPVOID,
    ]
    user32.SetTimer.restype = ctypes.c_size_t

    user32.KillTimer.argtypes = [wintypes.HWND, ctypes.c_size_t]
    user32.KillTimer.restype = wintypes.BOOL

    user32.SetForegroundWindow.argtypes = [wintypes.HWND]
    user32.SetForegroundWindow.restype = wintypes.BOOL

    user32.CreatePopupMenu.argtypes = []
    user32.CreatePopupMenu.restype = HMENU

    user32.DestroyMenu.argtypes = [HMENU]
    user32.DestroyMenu.restype = wintypes.BOOL

    user32.AppendMenuW.argtypes = [
        HMENU,
        wintypes.UINT,
        ctypes.c_size_t,
        wintypes.LPCWSTR,
    ]
    user32.AppendMenuW.restype = wintypes.BOOL

    user32.TrackPopupMenu.argtypes = [
        HMENU,
        wintypes.UINT,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_int,
        wintypes.HWND,
        ctypes.POINTER(wintypes.RECT),
    ]
    user32.TrackPopupMenu.restype = wintypes.BOOL

    user32.GetCursorPos.argtypes = [ctypes.POINTER(wintypes.POINT)]
    user32.GetCursorPos.restype = wintypes.BOOL

    user32.LoadImageW.argtypes = [
        wintypes.HINSTANCE,
        wintypes.LPCWSTR,
        wintypes.UINT,
        ctypes.c_int,
        ctypes.c_int,
        wintypes.UINT,
    ]
    user32.LoadImageW.restype = wintypes.HANDLE

    user32.LoadIconW.argtypes = [wintypes.HINSTANCE, wintypes.LPCWSTR]
    user32.LoadIconW.restype = wintypes.HICON

    user32.DestroyIcon.argtypes = [wintypes.HICON]
    user32.DestroyIcon.restype = wintypes.BOOL

    user32.MessageBoxW.argtypes = [
        wintypes.HWND,
        wintypes.LPCWSTR,
        wintypes.LPCWSTR,
        wintypes.UINT,
    ]
    user32.MessageBoxW.restype = ctypes.c_int

    shell32.Shell_NotifyIconW.argtypes = [
        wintypes.DWORD,
        ctypes.POINTER(NOTIFYICONDATAW),
    ]
    shell32.Shell_NotifyIconW.restype = wintypes.BOOL


def _build_tray_guid(port: int) -> Any:
    """Create a deterministic Win32 GUID to avoid duplicate/ghost tray icons."""
    try:
        exe_key = str(Path(sys.executable).resolve()).lower()
    except OSError:
        exe_key = str(sys.executable).lower()
    u = uuid.uuid5(uuid.NAMESPACE_DNS, f"cms-camera-viewer-tray:{int(port)}:{exe_key}")
    g = GUID()
    g.Data1 = u.fields[0]
    g.Data2 = u.fields[1]
    g.Data3 = u.fields[2]
    tail = u.bytes[8:]
    for i in range(8):
        g.Data4[i] = tail[i]
    return g


def format_tray_tooltip(status: dict[str, Any]) -> str:
    """Format a concise <=127-char Windows tray tooltip."""
    port = status.get("port", server_control.DEFAULT_PORT)
    devs = status.get("device_count")
    chs = status.get("channel_count")
    state_label = "Uyku Modu" if status.get("sleep_mode") else "Çalışıyor"
    if devs is not None and chs is not None:
        tip = f"CMS Camera Viewer — {state_label} (Port {port} | {devs} Cihaz / {chs} Kanal)"
    else:
        tip = f"CMS Camera Viewer — {state_label} (Port {port})"
    return tip[:127]


_active_tray_instance: "ServerTrayIcon | None" = None
_hidden_balloon_shown = False


def _atexit_cleanup() -> None:
    inst = _active_tray_instance
    if inst is not None:
        inst._delete_icon()


atexit.register(_atexit_cleanup)


def set_tray_sleep_mode(sleep: bool) -> bool:
    """Switch the active tray icon between active (green) and sleep (amber)."""
    inst = _active_tray_instance
    if inst is None or not inst.is_running:
        return False
    return inst.set_sleep_mode(sleep)


def notify_hidden_to_tray() -> bool:
    """Switch tray icon to sleep mode and display a one-time hide balloon notice."""
    global _hidden_balloon_shown
    set_tray_sleep_mode(True)
    if _hidden_balloon_shown:
        return False
    inst = _active_tray_instance
    if inst is None or not inst.is_running:
        return False
    _hidden_balloon_shown = True
    return inst.show_balloon(
        "CMS Camera Viewer arka planda çalışıyor",
        "Kamera akışları uyku moduna alındı. Ekranı açmak için tepsi ikonuna çift tıklayın.",
    )


class ServerTrayIcon:
    """Manages the Windows notification area icon and menu while CMS runs."""

    def __init__(
        self,
        port: int = server_control.DEFAULT_PORT,
        status_provider: Callable[[], dict[str, Any]] | None = None,
        confirm_exit: Callable[[], bool] | None = None,
    ) -> None:
        self._port = int(port)
        self._status_provider = status_provider
        self._confirm_exit_cb = confirm_exit
        self._thread: threading.Thread | None = None
        self._ready = threading.Event()
        self._stop_requested = threading.Event()
        self._hwnd: int = 0
        self._hicon_active: int = 0
        self._owns_hicon_active: bool = False
        self._hicon_sleep: int = 0
        self._owns_hicon_sleep: bool = False
        self._sleep_mode: bool = False
        self._wm_taskbar_created: int = 0
        self._class_name = f"CMSTrayWindow_{os.getpid()}_{id(self)}"
        self._wndproc_ref = None
        self._running = False
        self._use_guid = sys.platform.startswith("win")
        self._guid = _build_tray_guid(self._port) if sys.platform.startswith("win") else None

    @property
    def is_running(self) -> bool:
        return bool(
            self._running and self._thread is not None and self._thread.is_alive()
        )

    def _current_hicon(self) -> int:
        if self._sleep_mode and self._hicon_sleep:
            return self._hicon_sleep
        return self._hicon_active

    def set_sleep_mode(self, sleep: bool) -> bool:
        """Update sleep state and immediately refresh the tray icon & tooltip."""
        self._sleep_mode = bool(sleep)
        if sys.platform.startswith("win") and self._hwnd and self._running:
            try:
                user32.PostMessageW(self._hwnd, WM_TRAY_REFRESH, 0, 0)
                return True
            except Exception:  # noqa: BLE001
                return False
        return False

    def _snapshot_status(self) -> dict[str, Any]:
        info: dict[str, Any] = {
            "port": self._port,
            "version": server_control.APP_VERSION,
            "device_count": None,
            "channel_count": None,
            "sleep_mode": self._sleep_mode,
        }
        if self._status_provider is not None:
            try:
                provided = self._status_provider() or {}
                info.update(provided)
            except Exception:  # noqa: BLE001
                pass
        return info

    def _make_nid(self, flags: int, with_guid: bool = True) -> Any:
        nid = NOTIFYICONDATAW()
        nid.cbSize = ctypes.sizeof(NOTIFYICONDATAW)
        nid.hWnd = self._hwnd
        nid.uID = 1
        eff_flags = flags
        if with_guid and self._use_guid and self._guid is not None:
            eff_flags |= NIF_GUID
            nid.guidItem = self._guid
        nid.uFlags = eff_flags
        return nid

    def _add_or_modify_icon(self, modify: bool = False) -> bool:
        if not self._hwnd:
            return False
        base_flags = NIF_MESSAGE | NIF_ICON | NIF_TIP
        tip = format_tray_tooltip(self._snapshot_status())
        if not modify and self._use_guid and self._guid is not None:
            try:
                stale_nid = self._make_nid(NIF_GUID, with_guid=True)
                shell32.Shell_NotifyIconW(NIM_DELETE, ctypes.byref(stale_nid))
            except Exception:  # noqa: BLE001
                pass

        nid = self._make_nid(base_flags, with_guid=self._use_guid)
        nid.uCallbackMessage = WM_TRAYICON
        nid.hIcon = self._current_hicon()
        nid.szTip = tip
        ok = bool(
            shell32.Shell_NotifyIconW(
                NIM_MODIFY if modify else NIM_ADD, ctypes.byref(nid)
            )
        )
        if not ok and self._use_guid:
            self._use_guid = False
            nid_fallback = self._make_nid(base_flags, with_guid=False)
            nid_fallback.uCallbackMessage = WM_TRAYICON
            nid_fallback.hIcon = self._current_hicon()
            nid_fallback.szTip = tip
            ok = bool(
                shell32.Shell_NotifyIconW(
                    NIM_MODIFY if modify else NIM_ADD, ctypes.byref(nid_fallback)
                )
            )
        return ok

    def show_balloon(self, title: str, message: str) -> bool:
        """Show a native Windows notification balloon from the tray icon."""
        if not sys.platform.startswith("win") or not self._hwnd or not self._running:
            return False
        try:
            nid = self._make_nid(NIF_INFO, with_guid=self._use_guid)
            nid.szInfoTitle = title[:63]
            nid.szInfo = message[:255]
            nid.uTimeoutOrVersion = 4000
            nid.dwInfoFlags = NIIF_INFO
            return bool(shell32.Shell_NotifyIconW(NIM_MODIFY, ctypes.byref(nid)))
        except Exception:  # noqa: BLE001
            return False

    def _delete_icon(self) -> None:
        if not self._hwnd:
            return
        try:
            nid = self._make_nid(
                NIF_GUID if self._use_guid else 0, with_guid=self._use_guid
            )
            ok = bool(shell32.Shell_NotifyIconW(NIM_DELETE, ctypes.byref(nid)))
            if not ok and self._use_guid:
                nid2 = self._make_nid(0, with_guid=False)
                shell32.Shell_NotifyIconW(NIM_DELETE, ctypes.byref(nid2))
        except Exception:  # noqa: BLE001
            pass

    def _dismiss_tray_immediately(self) -> None:
        self._stop_requested.set()
        self._running = False
        if sys.platform.startswith("win") and self._hwnd:
            hwnd = self._hwnd
            try:
                user32.KillTimer(hwnd, 1)
            except Exception:  # noqa: BLE001
                pass
            self._delete_icon()
            try:
                user32.PostMessageW(hwnd, WM_CLOSE, 0, 0)
            except Exception:  # noqa: BLE001
                pass

    def _confirm_exit(self) -> bool:
        if self._confirm_exit_cb is not None:
            return bool(self._confirm_exit_cb())
        if not sys.platform.startswith("win"):
            return True
        res = user32.MessageBoxW(
            0,
            "CMS Camera Viewer masaüstü penceresini ve yerel izleme servisini tamamen kapatmak istiyor musunuz?",
            "CMS Camera Viewer — Çıkış",
            MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2 | MB_SETFOREGROUND | MB_TOPMOST,
        )
        return int(res) == IDYES

    def _handle_command(self, cmd_id: int) -> None:
        if cmd_id == CMD_OPEN_APP:
            server_control.show_or_launch_desktop_app()
        elif cmd_id == CMD_OPEN_SNAPSHOTS:
            try:
                snap = _snapshots_dir()
                snap.mkdir(parents=True, exist_ok=True)
                os.startfile(str(snap))
            except Exception as exc:  # noqa: BLE001
                log.warning("Snapshot klasörü açılamadı: %s", exc)
        elif cmd_id == CMD_TOGGLE_AUTOSTART:
            current = server_control.get_autostart_enabled()
            server_control.set_autostart_enabled(not current)
        elif cmd_id == CMD_RESTART:
            self._dismiss_tray_immediately()
            server_control.trigger_restart(delay=0.1)
        elif cmd_id == CMD_STOP:
            if not self._confirm_exit():
                return
            server_control.close_desktop_app_gracefully(wait_seconds=2.5)
            self._dismiss_tray_immediately()
            server_control.trigger_shutdown(delay=0.05)

    def _show_menu(self, hwnd: int) -> None:
        st = self._snapshot_status()
        hmenu = user32.CreatePopupMenu()
        if not hmenu:
            return
        try:
            port = st.get("port", self._port)
            ver = st.get("version", server_control.APP_VERSION)
            devs = st.get("device_count")
            chs = st.get("channel_count")
            state_label = "Uyku Modu (Tepside)" if st.get("sleep_mode") else "Çalışıyor"
            if devs is not None and chs is not None:
                status_line = f"Durum: {state_label} • {devs} Cihaz / {chs} Kanal"
            else:
                status_line = f"Durum: {state_label}"

            autostart_flags = MF_STRING | (
                MF_CHECKED if server_control.get_autostart_enabled() else 0
            )

            user32.AppendMenuW(
                hmenu,
                MF_STRING | MF_GRAYED,
                CMD_HEADER,
                f"CMS Camera Viewer v{ver} (Port {port})",
            )
            user32.AppendMenuW(
                hmenu, MF_STRING | MF_GRAYED, CMD_STATUS, status_line
            )
            user32.AppendMenuW(hmenu, MF_SEPARATOR, 0, None)
            user32.AppendMenuW(
                hmenu,
                MF_STRING,
                CMD_OPEN_APP,
                "CMS Komuta Merkezini Aç / Göster",
            )
            user32.AppendMenuW(
                hmenu,
                MF_STRING,
                CMD_OPEN_SNAPSHOTS,
                "Snapshot Klasörünü Aç",
            )
            user32.AppendMenuW(
                hmenu,
                autostart_flags,
                CMD_TOGGLE_AUTOSTART,
                "Windows Açılışında Başlat",
            )
            user32.AppendMenuW(hmenu, MF_SEPARATOR, 0, None)
            user32.AppendMenuW(
                hmenu,
                MF_STRING,
                CMD_RESTART,
                "Sunucuyu Yeniden Başlat",
            )
            user32.AppendMenuW(
                hmenu,
                MF_STRING,
                CMD_STOP,
                "Çıkış (CMS ve Sunucuyu Durdur)",
            )

            pt = wintypes.POINT()
            user32.GetCursorPos(ctypes.byref(pt))
            user32.SetForegroundWindow(hwnd)
            cmd = user32.TrackPopupMenu(
                hmenu,
                TPM_RIGHTBUTTON | TPM_NONOTIFY | TPM_RETURNCMD,
                pt.x,
                pt.y,
                0,
                hwnd,
                None,
            )
            user32.PostMessageW(hwnd, WM_NULL, 0, 0)
            if cmd:
                self._handle_command(int(cmd))
        finally:
            user32.DestroyMenu(hmenu)

    def _load_icon(self, sleep: bool = False) -> tuple[int, bool]:
        icon_path = find_tray_icon_file(sleep=sleep)
        if icon_path is not None:
            hicon = user32.LoadImageW(
                None,
                str(icon_path),
                IMAGE_ICON,
                0,
                0,
                LR_LOADFROMFILE | LR_DEFAULTSIZE,
            )
            if hicon:
                return int(hicon), True
        hicon = user32.LoadIconW(
            None, ctypes.cast(ctypes.c_void_p(IDI_APPLICATION), wintypes.LPCWSTR)
        )
        return int(hicon or 0), False

    def _run_loop(self) -> None:
        hinst = kernel32.GetModuleHandleW(None)
        self._wm_taskbar_created = int(
            user32.RegisterWindowMessageW("TaskbarCreated")
        )

        def _wndproc(hwnd, msg, wparam, lparam):
            if msg == WM_TRAYICON:
                event = int(lparam) & 0xFFFF
                if event == WM_RBUTTONUP:
                    self._show_menu(int(hwnd))
                    return 0
                if event == WM_LBUTTONDBLCLK:
                    server_control.show_or_launch_desktop_app()
                    return 0
            elif msg == WM_TRAY_REFRESH:
                self._add_or_modify_icon(modify=True)
                return 0
            elif msg == WM_TIMER:
                self._add_or_modify_icon(modify=True)
                return 0
            elif self._wm_taskbar_created and msg == self._wm_taskbar_created:
                self._add_or_modify_icon(modify=False)
                return 0
            elif msg == WM_CLOSE:
                user32.KillTimer(hwnd, 1)
                self._delete_icon()
                user32.DestroyWindow(hwnd)
                return 0
            elif msg == WM_DESTROY:
                user32.PostQuitMessage(0)
                return 0
            return user32.DefWindowProcW(hwnd, msg, wparam, lparam)

        self._wndproc_ref = WNDPROC(_wndproc)
        wc = WNDCLASSEXW()
        wc.cbSize = ctypes.sizeof(WNDCLASSEXW)
        wc.lpfnWndProc = self._wndproc_ref
        wc.hInstance = hinst
        wc.lpszClassName = self._class_name

        atom = user32.RegisterClassExW(ctypes.byref(wc))
        if not atom:
            log.warning("Tepsi pencere sınıfı kaydedilemedi.")
            self._ready.set()
            return

        try:
            hwnd = user32.CreateWindowExW(
                0,
                self._class_name,
                "CMS Camera Viewer Tray",
                0,
                0,
                0,
                0,
                0,
                None,
                None,
                hinst,
                None,
            )
            if not hwnd:
                log.warning("Tepsi mesaj penceresi oluşturulamadı.")
                self._ready.set()
                return

            self._hwnd = int(hwnd)
            self._hicon_active, self._owns_hicon_active = self._load_icon(sleep=False)
            self._hicon_sleep, self._owns_hicon_sleep = self._load_icon(sleep=True)
            added = self._add_or_modify_icon(modify=False)
            if not added:
                log.warning("Windows sistem tepsisi ikonu eklenemedi.")
                user32.DestroyWindow(self._hwnd)
                self._hwnd = 0
                self._ready.set()
                return

            self._running = True
            global _active_tray_instance
            _active_tray_instance = self
            user32.SetTimer(self._hwnd, 1, 5000, None)
            self._ready.set()

            msg = wintypes.MSG()
            while not self._stop_requested.is_set():
                ret = user32.GetMessageW(ctypes.byref(msg), None, 0, 0)
                if ret <= 0:
                    break
                user32.TranslateMessage(ctypes.byref(msg))
                user32.DispatchMessageW(ctypes.byref(msg))
        except Exception as exc:  # noqa: BLE001
            log.warning("Sistem tepsisi döngüsü hatası: %s", exc)
        finally:
            self._running = False
            self._delete_icon()
            if _active_tray_instance is self:
                _active_tray_instance = None
            for owns, handle in (
                (self._owns_hicon_active, self._hicon_active),
                (self._owns_hicon_sleep, self._hicon_sleep),
            ):
                if owns and handle:
                    try:
                        user32.DestroyIcon(handle)
                    except Exception:  # noqa: BLE001
                        pass
            self._hicon_active = 0
            self._hicon_sleep = 0
            self._owns_hicon_active = False
            self._owns_hicon_sleep = False
            self._hwnd = 0
            try:
                user32.UnregisterClassW(self._class_name, hinst)
            except Exception:  # noqa: BLE001
                pass
            self._ready.set()

    def start(self, wait_timeout: float = 2.0) -> bool:
        if not sys.platform.startswith("win"):
            return False
        if self._thread is not None and self._thread.is_alive():
            return self._running
        self._stop_requested.clear()
        self._ready.clear()
        self._thread = threading.Thread(
            target=self._run_loop, name="cms-tray", daemon=True
        )
        self._thread.start()
        self._ready.wait(timeout=wait_timeout)
        if not self._running:
            self._stop_requested.set()
            if self._thread is not None and self._thread.is_alive():
                self._thread.join(timeout=1.5)
            self._thread = None
        return self._running

    def stop(self) -> None:
        self._stop_requested.set()
        if sys.platform.startswith("win") and self._hwnd:
            try:
                user32.PostMessageW(self._hwnd, WM_CLOSE, 0, 0)
            except Exception:  # noqa: BLE001
                pass
        if self._thread is not None and self._thread.is_alive():
            self._thread.join(timeout=2.5)
        self._running = False
        self._thread = None
