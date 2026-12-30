"""THAANVI Album Studio — Production Mobile Command Center HTTP Server.

Bind: 0.0.0.0:8765 (Intended for Tailscale private network ONLY — never public internet!)
Auth: Constant-time X-Token header check on EVERY API/screen/touch/voice/job endpoint.
Features:
  - Rate limiting & temporary lockout on repeated bad PINs
  - Session / inactivity timeout tracking
  - Single-instance guard + graceful stop_server()
  - Live JPEG screen capture (GET /screen?q=55&w=1280) with X-Screen-Width/Height headers
  - Normalized touch, Unicode text dictation (Generative Fill / Tamil+English),
    and expanded allowlisted hotkey control (POST /touch)
  - Tamil + Tanglish + English voice command engine (POST /voice + POST /confirm)
  - Persistent sequential job queue (POST /job, GET /job/<id>, cancel, retry)
  - Emergency stop (POST /emergency-stop)
  - Safe redacted logs (GET /api/logs)
  - Serves responsive Android Chrome dashboard (remote_ui/)
"""

from __future__ import annotations

import json
import os
import re
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable
from urllib.parse import parse_qs, urlparse

from remote_actions import RemoteActionEngine
from remote_config import (
    DEFAULT_PORT,
    detect_lan_ip,
    get_connection_info,
    load_remote_config,
    save_remote_config,
)
from remote_logger import RemoteLogger
from remote_security import (
    SECURITY_HEADERS,
    SecurityGuard,
    load_or_create_token,
    parse_json_object,
    rotate_token,
)
from remote_voice import execute_action as execute_voice_command

try:
    from client_portal_publisher import FlipbookProjectManager
except ImportError:
    FlipbookProjectManager = None  # type: ignore[assignment]

_FLIPBOOK_SLUG_RE = re.compile(r"^[A-Za-z0-9_\-]+$")
_FLIPBOOK_IMG_RE = re.compile(r"^[A-Za-z0-9_\-]+\.(jpg|jpeg|png|webp)$", re.IGNORECASE)
_FLIPBOOK_MIME_TYPES: dict[str, str] = {
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".png": "image/png",
    ".webp": "image/webp",
}

PORT = DEFAULT_PORT

_INSTANCE_LOCK = threading.Lock()
_ACTIVE_HANDLE: dict[str, Any] | None = None
_TEXT_LOCK = threading.Lock()

# Strict allowlist of safe keyboard keys/hotkeys accepted via POST /touch type="hotkey"
_KEY_ALIASES: dict[str, str] = {
    "ctrl": "ctrl",
    "control": "ctrl",
    "shift": "shift",
    "alt": "alt",
    "win": "win",
    "meta": "win",
    "super": "win",
    "enter": "enter",
    "return": "enter",
    "esc": "esc",
    "escape": "esc",
    "tab": "tab",
    "space": "space",
    "backspace": "backspace",
    "delete": "delete",
    "del": "delete",
    "up": "up",
    "down": "down",
    "left": "left",
    "right": "right",
    "home": "home",
    "end": "end",
    "pgup": "pageup",
    "pgdn": "pagedown",
    "pageup": "pageup",
    "pagedown": "pagedown",
    "plus": "=",
    "+": "=",
    "-": "-",
    "=": "=",
}

_ALLOWED_SINGLE_KEYS: set[str] = {
    "enter", "esc", "tab", "space", "backspace", "delete",
    "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
    "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
}

_ALLOWED_HOTKEY_COMBOS: set[tuple[str, ...]] = {
    # Save / Export
    ("ctrl", "s"),
    ("ctrl", "shift", "s"),  # Save As / Original
    ("ctrl", "alt", "s"),    # Save a Copy (Photoshop)
    ("ctrl", "shift", "alt", "s"),
    # Undo / Redo / Clipboard / Select
    ("ctrl", "z"),
    ("ctrl", "shift", "z"),
    ("ctrl", "alt", "z"),
    ("ctrl", "y"),
    ("ctrl", "c"),
    ("ctrl", "v"),
    ("ctrl", "x"),
    ("ctrl", "a"),
    ("ctrl", "d"),
    # Photoshop transforms / zoom / layers
    ("ctrl", "t"),
    ("ctrl", "0"),
    ("ctrl", "="),
    ("ctrl", "-"),
    ("ctrl", "n"),
    ("ctrl", "o"),
    ("ctrl", "w"),
    ("ctrl", "j"),
    ("ctrl", "e"),
    ("ctrl", "shift", "n"),
    ("ctrl", "shift", "e"),
    ("ctrl", "shift", "i"),
    # Windows OS navigation
    ("alt", "tab"),
    ("alt", "shift", "tab"),
    ("alt", "f4"),
    ("win", "d"),
    ("win", "r"),
    ("win", "up"),
    ("win", "down"),
    ("win", "left"),
    ("win", "right"),
    ("ctrl", "shift", "esc"),
}


def _copy_text_clipboard(text: str) -> str | None:
    """Copy Unicode text (Tamil + English) to clipboard. Returns previous text if available."""
    try:
        import pyperclip  # type: ignore

        old = None
        try:
            old = pyperclip.paste()
        except Exception:
            old = None
        pyperclip.copy(text)
        return old if isinstance(old, str) else None
    except ImportError:
        pass

    # Windows-native fallback using ctypes CF_UNICODETEXT (zero extra package required)
    if os.name != "nt":
        raise RuntimeError("Install pyperclip on PC: pip install pyperclip")

    import ctypes

    CF_UNICODETEXT = 13
    GMEM_MOVEABLE = 0x0002
    user32 = ctypes.windll.user32
    kernel32 = ctypes.windll.kernel32
    kernel32.GlobalAlloc.argtypes = [ctypes.c_uint, ctypes.c_size_t]
    kernel32.GlobalAlloc.restype = ctypes.c_void_p
    kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
    kernel32.GlobalLock.restype = ctypes.c_void_p
    kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
    user32.GetClipboardData.argtypes = [ctypes.c_uint]
    user32.GetClipboardData.restype = ctypes.c_void_p
    user32.SetClipboardData.argtypes = [ctypes.c_uint, ctypes.c_void_p]
    user32.SetClipboardData.restype = ctypes.c_void_p

    old_text: str | None = None
    if not user32.OpenClipboard(None):
        raise RuntimeError("Clipboard is busy. Try again.")
    try:
        try:
            handle = user32.GetClipboardData(CF_UNICODETEXT)
            if handle:
                ptr = kernel32.GlobalLock(handle)
                if ptr:
                    try:
                        old_text = ctypes.wstring_at(ptr)
                    finally:
                        kernel32.GlobalUnlock(handle)
        except Exception:
            old_text = None

        raw = text.encode("utf-16-le") + b"\x00\x00"
        hmem = kernel32.GlobalAlloc(GMEM_MOVEABLE, len(raw))
        if not hmem:
            raise RuntimeError("Failed to allocate clipboard memory.")
        ptr = kernel32.GlobalLock(hmem)
        if not ptr:
            raise RuntimeError("Failed to lock clipboard memory.")
        try:
            ctypes.memmove(ptr, raw, len(raw))
        finally:
            kernel32.GlobalUnlock(hmem)

        user32.EmptyClipboard()
        user32.SetClipboardData(CF_UNICODETEXT, hmem)
    finally:
        user32.CloseClipboard()
    return old_text


def _handle_text_input(payload: dict[str, Any]) -> dict[str, Any]:
    """Pastes Tamil/English Unicode text into the currently focused PC input box."""
    raw_text = str(payload.get("text") or "").strip()
    if not raw_text:
        raise ValueError("Empty text for touch 'text' operation.")
    if len(raw_text) > 2000:
        raise ValueError("Text exceeds maximum length (2000 characters).")
    press_enter = bool(payload.get("press_enter", False))

    try:
        import pyautogui  # type: ignore
    except ImportError as exc:
        raise RuntimeError("pyautogui not installed on PC. Run: pip install pyautogui pyperclip") from exc

    with _TEXT_LOCK:
        old_clip = _copy_text_clipboard(raw_text)
        time.sleep(0.08)
        pyautogui.hotkey("ctrl", "v")
        time.sleep(0.12)
        if press_enter:
            pyautogui.press("enter")
        if old_clip is not None:
            try:
                time.sleep(0.18)
                _copy_text_clipboard(old_clip)
            except Exception:
                pass

    return {
        "status": "ok",
        "operation": "text",
        "typed": raw_text,
        "press_enter": press_enter,
        "reply_tamil": (
            f'"{raw_text}" டைப் பண்ணி Generate (Enter) அனுப்பியாச்சு.'
            if press_enter
            else f'"{raw_text}" டைப் பண்ணியாச்சு.'
        ),
    }


def _normalize_hotkey_keys(raw_keys: Any) -> list[str]:
    if not isinstance(raw_keys, list):
        return []
    out: list[str] = []
    for k in raw_keys:
        norm = _KEY_ALIASES.get(str(k).lower().strip(), str(k).lower().strip())
        if norm:
            out.append(norm)
    return out


def _handle_extended_hotkey(payload: dict[str, Any]) -> dict[str, Any] | None:
    """Handles allowlisted single keys & combos (Save As, Save a Copy, OS hotkeys).
    Returns None if keys aren't matched so caller can delegate to engine.touch.execute().
    """
    keys = _normalize_hotkey_keys(payload.get("keys"))
    if not keys:
        return None

    is_single = len(keys) == 1 and keys[0] in _ALLOWED_SINGLE_KEYS
    is_combo = tuple(keys) in _ALLOWED_HOTKEY_COMBOS
    if not is_single and not is_combo:
        return None

    try:
        import pyautogui  # type: ignore
    except ImportError as exc:
        raise RuntimeError("pyautogui not installed on PC. Run: pip install pyautogui") from exc

    if is_single:
        pyautogui.press(keys[0])
    else:
        pyautogui.hotkey(*keys)

    combo_label = "+".join(k.upper() for k in keys)
    return {
        "status": "ok",
        "operation": "hotkey",
        "keys": keys,
        "reply_tamil": f"{combo_label} அழுத்தியாச்சு.",
    }


def load_token(base_dir: str | Path) -> str:
    """Backward-compatible helper loading or creating remote_token.txt."""
    return load_or_create_token(base_dir)


def local_ip() -> str:
    """Backward-compatible LAN IP helper."""
    return detect_lan_ip()


class _ReusableRemoteServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = os.name != "nt"

    def server_bind(self) -> None:
        if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()


def _build_handler(
    *,
    base_dir: Path,
    ui_dir: Path,
    engine: RemoteActionEngine,
    security: SecurityGuard,
    logger: RemoteLogger,
    port: int,
) -> type[BaseHTTPRequestHandler]:
    max_bytes = int(engine.cfg.get("max_request_bytes", 1024 * 1024))
    albums_dir = (base_dir / "albums").resolve()
    flipbook_mgr = (
        FlipbookProjectManager(
            base_dir,
            normal_base_url=f"http://{detect_lan_ip()}:{port}",
        )
        if FlipbookProjectManager is not None
        else None
    )

    def _read_flipbook_registry() -> dict[str, Any]:
        if flipbook_mgr is not None:
            return flipbook_mgr.load_registry()
        reg_path = albums_dir / "projects.json"
        if not reg_path.is_file():
            return {"updated_at": "", "projects": {}}
        try:
            data = json.loads(reg_path.read_text(encoding="utf-8"))
            if isinstance(data, dict) and isinstance(data.get("projects"), dict):
                return data
        except Exception:
            pass
        return {"updated_at": "", "projects": {}}

    def _safe_flipbook_path(*parts: str) -> Path | None:
        try:
            candidate = albums_dir.joinpath(*parts).resolve()
            candidate.relative_to(albums_dir)
            return candidate
        except (ValueError, OSError):
            return None

    def _flipbook_is_active(slug: str) -> tuple[bool, dict[str, Any] | None]:
        reg = _read_flipbook_registry()
        entry = (reg.get("projects") or {}).get(slug)
        if isinstance(entry, dict) and entry.get("active") is False:
            return False, entry
        return True, entry if isinstance(entry, dict) else None

    class CommandCenterHandler(BaseHTTPRequestHandler):
        server_version = "ThaanviCommandCenter"
        sys_version = ""

        def log_message(self, fmt: str, *args: Any) -> None:
            # Never log raw query strings or headers (prevents accidental token leaks)
            return

        def _client_ip(self) -> str:
            try:
                return str(self.client_address[0])
            except Exception:
                return "unknown"

        def _write_headers(
            self,
            code: int,
            content_type: str,
            length: int,
            *,
            no_cache: bool = True,
            extra_headers: dict[str, str] | None = None,
        ) -> None:
            self.send_response(code)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(length))
            for hk, hv in SECURITY_HEADERS.items():
                self.send_header(hk, hv)
            if extra_headers:
                for hk, hv in extra_headers.items():
                    self.send_header(hk, hv)
            if no_cache:
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
                self.send_header("Pragma", "no-cache")
                self.send_header("Expires", "0")
            self.end_headers()

        def _send_bytes(
            self,
            code: int,
            body: bytes,
            content_type: str,
            *,
            no_cache: bool = True,
            extra_headers: dict[str, str] | None = None,
        ) -> None:
            try:
                self._write_headers(
                    code,
                    content_type,
                    len(body),
                    no_cache=no_cache,
                    extra_headers=extra_headers,
                )
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass

        def _send_json(self, code: int, payload: dict[str, Any]) -> None:
            raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self._send_bytes(code, raw, "application/json; charset=utf-8", no_cache=True)

        def _send_static(self, filename: str, content_type: str) -> None:
            # Strictly serve only allowlisted static UI filenames inside remote_ui/
            fpath = ui_dir / filename
            if not fpath.is_file():
                self._send_json(404, {"status": "error", "error": f"UI asset missing: {filename}"})
                return
            try:
                data = fpath.read_bytes()
            except OSError:
                self._send_json(500, {"status": "error", "error": "Failed to read UI asset."})
                return
            self._send_bytes(200, data, content_type, no_cache=True)

        def _require_auth(self) -> bool:
            ip = self._client_ip()
            provided = self.headers.get("X-Token", "")
            ok, code, msg = security.authenticate(ip, provided)
            if not ok:
                logger.warning("auth_failed", msg, client_ip=ip, path=urlparse(self.path).path, status=code)
                self._send_json(code, {"status": "error", "error": msg})
                return False
            return True

        def _read_json(self) -> dict[str, Any] | None:
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                self._send_json(400, {"status": "error", "error": "Invalid Content-Length."})
                return None
            if length < 0 or length > max_bytes:
                self._send_json(413, {"status": "error", "error": "Request body exceeds allowed size."})
                return None
            raw = self.rfile.read(length) if length else b"{}"
            data, code, err = parse_json_object(raw, self.headers.get("Content-Type", ""), max_bytes=max_bytes)
            if data is None:
                self._send_json(code, {"status": "error", "error": err})
                return None
            return data

        # ---------------------------------------------------------------- GET
        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path
            qs = parse_qs(parsed.query)

            # Static Mobile Web UI shell (contains NO secrets or private data)
            if path in ("/", "/index.html"):
                return self._send_static("index.html", "text/html; charset=utf-8")
            if path == "/style.css":
                return self._send_static("style.css", "text/css; charset=utf-8")
            if path == "/app.js":
                return self._send_static("app.js", "application/javascript; charset=utf-8")

            # Public multi-project 3D Flipbook "Normal Link" routes (PIN-gated client-side;
            # server strictly enforces active/stopped state on /sheets/ and blocks path traversal)
            if path == "/flipbook":
                self.send_response(301)
                self.send_header("Location", "/flipbook/")
                self.end_headers()
                return
            if path in ("/flipbook/", "/flipbook/index.html"):
                idx_file = _safe_flipbook_path("index.html")
                if not idx_file or not idx_file.is_file():
                    return self._send_json(404, {"status": "error", "error": "Flipbook portal index not found."})
                return self._send_bytes(200, idx_file.read_bytes(), "text/html; charset=utf-8", no_cache=True)
            if path == "/flipbook/projects.json":
                return self._send_json(200, _read_flipbook_registry())

            m_fb_noslash = re.fullmatch(r"/flipbook/([A-Za-z0-9_\-]+)", path)
            if m_fb_noslash:
                slug = m_fb_noslash.group(1)
                self.send_response(301)
                self.send_header("Location", f"/flipbook/{slug}/")
                self.end_headers()
                return

            m_fb_page = re.fullmatch(r"/flipbook/([A-Za-z0-9_\-]+)/(?:index\.html)?", path)
            if m_fb_page:
                slug = m_fb_page.group(1)
                if not _FLIPBOOK_SLUG_RE.fullmatch(slug):
                    return self._send_json(400, {"status": "error", "error": "Invalid flipbook slug."})
                idx_file = _safe_flipbook_path(slug, "index.html")
                if not idx_file or not idx_file.is_file():
                    return self._send_json(404, {"status": "error", "error": "Flipbook project not found."})
                return self._send_bytes(200, idx_file.read_bytes(), "text/html; charset=utf-8", no_cache=True)

            m_fb_sheet = re.fullmatch(r"/flipbook/([A-Za-z0-9_\-]+)/sheets/([^/]+)", path)
            if m_fb_sheet:
                slug, fname = m_fb_sheet.group(1), m_fb_sheet.group(2)
                if not _FLIPBOOK_SLUG_RE.fullmatch(slug) or not _FLIPBOOK_IMG_RE.fullmatch(fname):
                    return self._send_json(400, {"status": "error", "error": "Invalid flipbook sheet path."})
                active, entry = _flipbook_is_active(slug)
                if not active:
                    msg = (entry or {}).get("closed_message") or "This album preview has been stopped by the studio."
                    return self._send_json(403, {"status": "stopped", "error": msg})
                img_file = _safe_flipbook_path(slug, "sheets", fname)
                if not img_file or not img_file.is_file():
                    return self._send_json(404, {"status": "error", "error": "Sheet image not found."})
                mime = _FLIPBOOK_MIME_TYPES.get(img_file.suffix.lower(), "application/octet-stream")
                return self._send_bytes(200, img_file.read_bytes(), mime, no_cache=True)

            # Every API / screen / job endpoint MUST authenticate via X-Token!
            if not self._require_auth():
                return

            if path == "/ping":
                return self._send_bytes(200, b"ok", "text/plain; charset=utf-8")

            if path == "/api/status":
                conn = get_connection_info(port=port, server_running=True)
                data = engine.get_full_status(conn)
                data["session"] = security.get_session_state(self._client_ip())
                return self._send_json(200, data)

            if path == "/api/projects":
                return self._send_json(200, {"status": "ok", "projects": engine.list_projects()})

            if path == "/api/flipbooks":
                if flipbook_mgr is not None:
                    projects = flipbook_mgr.list_projects()
                else:
                    projects = list((_read_flipbook_registry().get("projects") or {}).values())
                return self._send_json(200, {"status": "ok", "projects": projects})

            if path == "/api/designs":
                cat = (qs.get("category") or ["All"])[0]
                query = (qs.get("q") or [""])[0]
                return self._send_json(200, {"status": "ok", "designs": engine.list_design_bundles(category=cat, query=query)})

            if path == "/api/photos":
                raw_kind = (qs.get("kind") or qs.get("category") or ["all"])[0].lower().strip()
                if raw_kind.startswith("cand"):
                    kind = "candid"
                elif raw_kind.startswith("trad"):
                    kind = "trad"
                else:
                    kind = "all"
                query = (qs.get("q") or qs.get("search") or [""])[0]
                folder = (qs.get("folder") or [""])[0]
                limit = int((qs.get("limit") or ["180"])[0] or 180)
                return self._send_json(200, engine.browse_photos(kind=kind, query=query, folder_override=folder, limit=min(400, max(1, limit))))

            if path == "/api/psd":
                query = (qs.get("q") or qs.get("search") or [""])[0]
                folder = (qs.get("folder") or [""])[0]
                limit = int((qs.get("limit") or ["120"])[0] or 120)
                return self._send_json(200, engine.browse_psds(query=query, folder_override=folder, limit=min(300, max(1, limit))))

            if path == "/api/thumb":
                fpath = (qs.get("path") or [""])[0]
                raw_max = (qs.get("max_side") or qs.get("size") or [""])[0]
                default_side = 960 if fpath.lower().endswith(".psd") else 360
                try:
                    max_side = int(raw_max) if raw_max else default_side
                except ValueError:
                    max_side = default_side
                max_side = max(120, min(1600, max_side))
                res = engine.get_thumbnail_jpeg(fpath, max_side=max_side)
                if not res:
                    return self._send_json(404, {"status": "error", "error": "Thumbnail not available."})
                return self._send_bytes(200, res[0], res[1], no_cache=True)

            if path == "/api/preview":
                prev = engine.get_latest_preview_info()
                if not prev.get("has_preview"):
                    return self._send_json(404, {"status": "error", "error": "No sheet preview available."})
                res = engine.get_thumbnail_jpeg(prev["path"], max_side=1200)
                if not res:
                    return self._send_json(500, {"status": "error", "error": "Preview render failed."})
                return self._send_bytes(200, res[0], res[1], no_cache=True)

            if path == "/api/jobs":
                return self._send_json(200, {"status": "ok", "jobs": engine.job_queue.list_jobs(60)})

            m_job = re.fullmatch(r"/job/([A-Za-z0-9_\-]+)", path)
            if m_job:
                job = engine.job_queue.get(m_job.group(1))
                if not job:
                    return self._send_json(404, {"status": "error", "error": "Job not found."})
                return self._send_json(200, {"status": "ok", "job": job})

            if path == "/api/logs":
                limit = int((qs.get("limit") or ["60"])[0] or 60)
                return self._send_json(200, {"status": "ok", "logs": logger.get_recent(limit)})

            if path == "/api/settings":
                safe_cfg = {
                    "screen_default_quality": engine.cfg.get("screen_default_quality", 55),
                    "screen_default_width": engine.cfg.get("screen_default_width", 1280),
                    "voice_language": engine.cfg.get("voice_language", "ta-IN"),
                    "session_timeout_seconds": engine.cfg.get("session_timeout_seconds", 3600),
                    "inactivity_timeout_seconds": engine.cfg.get("inactivity_timeout_seconds", 1800),
                }
                return self._send_json(200, {"status": "ok", "settings": safe_cfg})

            if path == "/screen":
                try:
                    q_raw = (qs.get("q") or qs.get("quality") or [str(engine.cfg.get("screen_default_quality", 55))])[0]
                    w_raw = (qs.get("w") or qs.get("width") or [str(engine.cfg.get("screen_default_width", 1280))])[0]
                    q = int(q_raw)
                    w = int(w_raw)
                except ValueError:
                    return self._send_json(400, {"status": "error", "error": "Invalid q or w parameter."})
                try:
                    data, out_w, out_h = engine.streamer.capture_jpeg(quality=q, width=w)
                    self._send_bytes(
                        200,
                        data,
                        "image/jpeg",
                        no_cache=True,
                        extra_headers={
                            "X-Screen-Width": str(out_w),
                            "X-Screen-Height": str(out_h),
                        },
                    )
                except Exception as exc:
                    logger.error("screen_capture_failed", str(exc))
                    self._send_json(500, {"status": "error", "error": f"Screen capture error: {exc}"})
                return

            self._send_json(404, {"status": "error", "error": "Endpoint not found."})

        # ---------------------------------------------------------------- POST
        def do_POST(self) -> None:
            parsed = urlparse(self.path)
            path = parsed.path

            if not self._require_auth():
                return

            data = self._read_json()
            if data is None:
                return

            if path == "/touch":
                op_type = str(data.get("type") or "").lower().strip()
                try:
                    if op_type == "text":
                        res = _handle_text_input(data)
                        logger.info("touch_text", f"len={len(str(data.get('text') or ''))} enter={bool(data.get('press_enter'))}")
                        return self._send_json(200, res)

                    if op_type == "hotkey":
                        ext_res = _handle_extended_hotkey(data)
                        if ext_res is not None:
                            logger.info("touch_hotkey", f"keys={ext_res.get('keys')}")
                            return self._send_json(200, ext_res)

                    # Modifier-held tap (Ctrl+Click / Shift+Click) for Photoshop multi-select
                    mods: list[str] = []
                    raw_mods = data.get("modifiers")
                    if isinstance(raw_mods, list):
                        for m in raw_mods:
                            ms = str(m).lower().strip()
                            if ms in ("ctrl", "shift", "alt") and ms not in mods:
                                mods.append(ms)
                    for flag in ("ctrl", "shift", "alt"):
                        if data.get(flag) and flag not in mods:
                            mods.append(flag)

                    clean_data = {
                        k: v for k, v in data.items()
                        if k not in ("modifiers", "ctrl", "shift", "alt")
                    }

                    if mods and op_type in ("tap", "click", "double_tap", "right_click"):
                        try:
                            import pyautogui  # type: ignore
                        except ImportError as exc:
                            raise RuntimeError("pyautogui not installed on PC. Run: pip install pyautogui") from exc

                        held: list[str] = []
                        try:
                            for m in mods:
                                pyautogui.keyDown(m)
                                held.append(m)
                            time.sleep(0.03)
                            res = engine.touch.execute(clean_data)
                            time.sleep(0.03)
                        finally:
                            for m in reversed(held):
                                try:
                                    pyautogui.keyUp(m)
                                except Exception:
                                    pass
                        code = 200 if res.get("status") == "ok" else 423
                        res["modifiers"] = mods
                        return self._send_json(code, res)

                    res = engine.touch.execute(clean_data)
                    code = 200 if res.get("status") == "ok" else 423
                    return self._send_json(code, res)
                except ValueError as exc:
                    return self._send_json(400, {"status": "error", "error": str(exc)})
                except Exception as exc:
                    logger.error("touch_error", str(exc))
                    return self._send_json(500, {"status": "error", "error": f"Touch error: {exc}"})

            if path == "/voice":
                text = str(data.get("text") or "").strip()
                if not text:
                    return self._send_json(400, {"status": "error", "error": "Empty voice text."})
                try:
                    res = execute_voice_command(text, engine, security)
                except Exception as exc:
                    logger.error("voice_engine_error", str(exc))
                    res = {"status": "error", "error": str(exc)}

                # Fallback for core album-build commands if remote_voice didn't match
                if res.get("status") not in ("ok", "confirm_required"):
                    low = text.lower()
                    direct_action = None
                    if any(k in low for k in ("one click", "full album", "முழு ஆல்பம்", "ஒன் கிளிக்")):
                        direct_action = "one_click"
                    elif any(k in low for k in ("build all", "build album", "album build", "album ready", "ஆல்பம் பில்", "ஆல்பம் ரெடி")):
                        direct_action = "build_all"
                    elif any(k in low for k in ("auto psd", "ஆட்டோ")):
                        direct_action = "auto_psd"
                    elif any(k in low for k in ("save psd", "jpg export", "சேவ் பிஎஸ்டி")):
                        direct_action = "save"
                    if direct_action:
                        exec_res = engine.execute_action(direct_action, {})
                        res = {
                            **exec_res,
                            "action_id": direct_action,
                            "reply_tamil": (
                                f"{direct_action} தொடங்கியாச்சு."
                                if exec_res.get("status") == "ok"
                                else f"{direct_action} தோல்வி."
                            ),
                        }

                logger.info("voice_command", f"action={res.get('action_id')} status={res.get('status')}")
                return self._send_json(200, res)

            if path == "/confirm":
                action_id = str(data.get("action_id") or "").strip()
                confirm_id = str(data.get("confirm_id") or "").strip()
                target_key = str(data.get("target_key") or "").strip()
                approved = bool(data.get("approved", False))
                if not action_id:
                    return self._send_json(400, {"status": "error", "error": "action_id is required."})
                ok, pc, msg = security.consume_confirmation(
                    action_id=action_id,
                    confirm_id=confirm_id,
                    target_key=target_key,
                    approved=approved,
                )
                if not ok:
                    code = 200 if (pc is not None and not approved) else 400
                    return self._send_json(code, {
                        "status": "cancelled" if (pc is not None and not approved) else "error",
                        "action_id": action_id,
                        "message": msg,
                        "reply_tamil": "சரி, ரத்து பண்ணிட்டேன்." if (pc is not None and not approved) else "உறுதிப்படுத்தல் காலாவதியாயிடுச்சு.",
                    })
                exec_res = engine.execute_action(action_id, pc.payload if pc else {})
                logger.warning("confirmed_action", f"Executed confirmed {action_id}", status=exec_res.get("status"))
                return self._send_json(200, {
                    **exec_res,
                    "reply_tamil": "உறுதிப்படுத்திய பிறகு செயல்படுத்திட்டேன்." if exec_res.get("status") == "ok" else "செயல்படுத்த முடியல.",
                })

            if path == "/action":
                action_name = str(data.get("action") or "").strip()
                params = data.get("params") if isinstance(data.get("params"), dict) else {}
                # Accept flattened or aliased PSD/photo path keys gracefully
                if not params:
                    params = {k: v for k, v in data.items() if k != "action"}
                psd_val = params.get("psd_path") or params.get("psd") or params.get("path") or params.get("file")
                if psd_val and action_name.lower() in ("open_psd", "select_masks", "place_photos"):
                    params.setdefault("path", psd_val)
                    params.setdefault("psd_path", psd_val)
                    params.setdefault("psd", psd_val)
                if not action_name:
                    return self._send_json(400, {"status": "error", "error": "action is required."})
                # Destructive delete ALWAYS requires confirmation even via /action!
                if action_name.lower() in ("delete", "delete_selected"):
                    pc = security.create_confirmation(
                        action_id="delete_selected",
                        target_key="action_delete_selected",
                        description="Delete selected photos (trash / undoable)",
                    )
                    return self._send_json(200, {
                        "status": "confirm_required",
                        "action_id": "delete_selected",
                        "confirm_id": pc.confirm_id,
                        "target_key": pc.target_key,
                        "reply_tamil": "இதை டெலீட் பண்ணலாமா? உறுதி பண்ணுங்க.",
                    })
                if action_name.lower() in ("stop_flipbook", "open_flipbook", "create_flipbook_project"):
                    if flipbook_mgr is None:
                        return self._send_json(500, {
                            "status": "error",
                            "error": "client_portal_publisher.py not available alongside remote_server.py.",
                        })
                    act_low = action_name.lower()
                    try:
                        if act_low == "create_flipbook_project":
                            title = str(params.get("title") or "").strip()
                            if not title:
                                return self._send_json(400, {"status": "error", "error": "title is required."})
                            create_kw: dict[str, Any] = {
                                "pin": str(params["pin"]) if params.get("pin") else None,
                                "sheet_count": int(params.get("sheet_count") or 0),
                                "has_cover": bool(params.get("has_cover", False)),
                            }
                            custom_msg = str(params.get("closed_message") or "").strip()
                            if custom_msg:
                                create_kw["closed_message"] = custom_msg
                            proj = flipbook_mgr.create_new_project(title, **create_kw)
                            logger.info("flipbook_create", f"slug={proj.get('slug')}")
                            return self._send_json(200, {"status": "ok", "action": act_low, "project": proj})
                        slug = str(params.get("slug") or params.get("project_id") or "").strip()
                        if not slug:
                            return self._send_json(400, {"status": "error", "error": "slug is required."})
                        is_open = act_low == "open_flipbook"
                        closed_msg = str(params.get("closed_message") or "").strip()
                        proj = flipbook_mgr.set_project_active(slug, is_open, closed_message=closed_msg)
                        logger.info("flipbook_toggle", f"slug={slug} active={is_open}")
                        return self._send_json(200, {"status": "ok", "action": act_low, "project": proj})
                    except KeyError as exc:
                        return self._send_json(404, {"status": "error", "error": str(exc)})
                    except ValueError as exc:
                        return self._send_json(400, {"status": "error", "error": str(exc)})
                res = engine.execute_action(action_name, params)
                logger.info("remote_action", f"action={action_name} status={res.get('status')}")
                return self._send_json(200 if res.get("status") == "ok" else 400, res)

            if path == "/cmd":
                # Backward-compatible endpoint for older Lakshu phone app
                cmd = str(data.get("command") or "").strip()
                if not cmd:
                    return self._send_json(400, {"status": "error", "error": "command is required."})
                if cmd.lower() in ("delete", "delete_selected"):
                    pc = security.create_confirmation(
                        action_id="delete_selected",
                        target_key="cmd_delete_selected",
                        description="Delete selected photos",
                    )
                    return self._send_json(200, {
                        "status": "confirm_required",
                        "action_id": "delete_selected",
                        "confirm_id": pc.confirm_id,
                    })
                res = engine.execute_action(cmd)
                return self._send_json(200 if res.get("status") == "ok" else 400, res)

            if path == "/job":
                action_name = str(data.get("action") or "").strip()
                params = data.get("params") if isinstance(data.get("params"), dict) else {}
                if not action_name or action_name.lower() not in engine.ALLOWED_STUDIO_ACTIONS:
                    return self._send_json(400, {"status": "error", "error": f"Action not allowed for job: {action_name}"})
                job, created = engine.job_queue.enqueue(action_name, params)
                if job.get("status") == "blocked":
                    return self._send_json(423, job)
                return self._send_json(201 if created else 200, {"status": "ok", "created": created, "job": job})

            m_cancel = re.fullmatch(r"/job/([A-Za-z0-9_\-]+)/cancel", path)
            if m_cancel:
                ok, msg = engine.job_queue.cancel(m_cancel.group(1))
                return self._send_json(200 if ok else 400, {"status": "ok" if ok else "error", "message": msg})

            m_retry = re.fullmatch(r"/job/([A-Za-z0-9_\-]+)/retry", path)
            if m_retry:
                ok, job, msg = engine.job_queue.retry(m_retry.group(1))
                return self._send_json(200 if ok else 400, {"status": "ok" if ok else "error", "message": msg, "job": job})

            if path == "/emergency-stop":
                res = engine.emergency_stop()
                return self._send_json(200, res)

            if path == "/api/settings":
                allowed_keys = (
                    "screen_default_quality",
                    "screen_default_width",
                    "voice_language",
                    "session_timeout_seconds",
                    "inactivity_timeout_seconds",
                )
                updates = {k: data[k] for k in allowed_keys if k in data}
                if updates:
                    engine.cfg = save_remote_config(base_dir, updates)
                    security.session_timeout_seconds = max(60, int(engine.cfg.get("session_timeout_seconds", 3600)))
                    security.inactivity_timeout_seconds = max(60, int(engine.cfg.get("inactivity_timeout_seconds", 1800)))
                return self._send_json(200, {"status": "ok", "settings": updates})

            self._send_json(404, {"status": "error", "error": "Endpoint not found."})

        def do_OPTIONS(self) -> None:
            self._write_headers(204, "text/plain", 0, no_cache=True)

    return CommandCenterHandler


def start(
    app: Any,
    base_dir: str | Path,
    actions: dict[str, Callable[[], Any]] | None = None,
    port: int = PORT,
    *,
    ps_bridge: Any = None,
) -> dict[str, Any] | None:
    """Start the single-instance secure remote server on 0.0.0.0:<port>."""
    global _ACTIVE_HANDLE
    with _INSTANCE_LOCK:
        if _ACTIVE_HANDLE is not None and _ACTIVE_HANDLE.get("running"):
            return _ACTIVE_HANDLE

        base = Path(base_dir)
        cfg = load_remote_config(base)
        bind_port = int(port or cfg.get("port", DEFAULT_PORT))
        token = load_or_create_token(base)
        logger = RemoteLogger(base)
        security = SecurityGuard(
            token,
            max_failures=int(cfg.get("max_auth_failures", 5)),
            window_seconds=int(cfg.get("auth_window_seconds", 60)),
            lockout_seconds=int(cfg.get("lockout_seconds", 120)),
            session_timeout_seconds=int(cfg.get("session_timeout_seconds", 3600)),
            inactivity_timeout_seconds=int(cfg.get("inactivity_timeout_seconds", 1800)),
            confirm_ttl_seconds=int(cfg.get("confirm_ttl_seconds", 45)),
        )
        engine = RemoteActionEngine(app, base, actions_map=actions, ps_bridge=ps_bridge, logger=logger)
        ui_dir = base / "remote_ui"
        ui_dir.mkdir(parents=True, exist_ok=True)

        handler_cls = _build_handler(
            base_dir=base,
            ui_dir=ui_dir,
            engine=engine,
            security=security,
            logger=logger,
            port=bind_port,
        )
        try:
            srv = _ReusableRemoteServer((str(cfg.get("host", "0.0.0.0")), bind_port), handler_cls)
        except OSError as exc:
            logger.error("server_bind_failed", f"Port {bind_port} bind failed: {exc}")
            return None

        thread = threading.Thread(target=srv.serve_forever, name="ThaanviRemoteServer", daemon=True)
        thread.start()

        conn = get_connection_info(port=bind_port, server_running=True)
        logger.info("server_started", f"Listening on 0.0.0.0:{bind_port}", tailscale=conn["tailscale_ip"], lan=conn["lan_ip"])

        handle: dict[str, Any] = {
            "ip": conn["tailscale_ip"] or conn["lan_ip"],
            "lan_ip": conn["lan_ip"],
            "tailscale_ip": conn["tailscale_ip"],
            "port": bind_port,
            "mobile_url": conn["mobile_url"],
            "token": token,
            "server": srv,
            "thread": thread,
            "engine": engine,
            "security": security,
            "logger": logger,
            "running": True,
            "base_dir": str(base),
        }
        _ACTIVE_HANDLE = handle
        return handle


def stop_server(handle: dict[str, Any] | None = None) -> bool:
    """Gracefully shut down the remote server and clear single-instance handle."""
    global _ACTIVE_HANDLE
    with _INSTANCE_LOCK:
        target = handle or _ACTIVE_HANDLE
        if target is None:
            return False
        srv = target.get("server")
        if srv is not None:
            try:
                srv.shutdown()
                srv.server_close()
            except Exception:
                pass
        target["running"] = False
        if target.get("logger"):
            target["logger"].info("server_stopped", "Remote server shut down cleanly.")
        if target is _ACTIVE_HANDLE:
            _ACTIVE_HANDLE = None
        return True


def regenerate_pin(handle: dict[str, Any] | None = None) -> str | None:
    target = handle or _ACTIVE_HANDLE
    if target is None:
        return None
    new_pin = rotate_token(target["base_dir"])
    target["token"] = new_pin
    if target.get("security"):
        target["security"].set_token(new_pin)
    if target.get("logger"):
        target["logger"].warning("pin_rotated", "Pairing PIN was rotated.")
    return new_pin


def is_running() -> bool:
    with _INSTANCE_LOCK:
        return bool(_ACTIVE_HANDLE and _ACTIVE_HANDLE.get("running"))


def get_active_handle() -> dict[str, Any] | None:
    with _INSTANCE_LOCK:
        return _ACTIVE_HANDLE
