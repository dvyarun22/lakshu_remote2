"""Secure, zero-Flask ThreadingHTTPServer for THAANVI Client Proofing & 3D Flipbook Portal.

Security features:
  - Strict per-project 4-digit PIN authentication (constant-time hmac.compare_digest)
  - Signed HttpOnly SameSite=Lax session cookies (scoped to each slug)
  - Rate limiting & temporary lockout after repeated wrong PIN attempts
  - Strict path sandboxing (clients can NEVER browse other folders or files on the PC)
  - Server-side watermarked preview JPEG cache (max 1280px, quality 75)
  - No-cache headers on private API & preview images
"""

from __future__ import annotations

import hmac
import html
import json
import os
import secrets
import threading
import time
import urllib.parse
from http import cookies
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Callable, Dict, Optional, Tuple

from . import storage, watermark

import app_paths as _ap

TEMPLATES_DIR = _ap.resolve_resource("client_portal", "templates")
MAX_JSON_BODY = 64 * 1024  # 64 KB
MAX_UPLOAD_BYTES = 45 * 1024 * 1024  # 45 MB per photo
SESSION_TTL_SEC = 12 * 3600
MAX_PIN_FAILS = 6
LOCKOUT_SEC = 180


def _load_template(name: str) -> str:
    path = os.path.join(TEMPLATES_DIR, name)
    with open(path, "r", encoding="utf-8") as fh:
        return fh.read()


class _SessionStore:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._sessions: Dict[str, Tuple[str, float]] = {}
        self._fails: Dict[str, Tuple[int, float]] = {}

    def is_locked_out(self, client_key: str) -> int:
        with self._lock:
            cnt, until = self._fails.get(client_key, (0, 0.0))
            if until > time.time():
                return int(until - time.time()) + 1
            if until and until <= time.time():
                self._fails.pop(client_key, None)
            return 0

    def record_fail(self, client_key: str) -> int:
        with self._lock:
            cnt, _ = self._fails.get(client_key, (0, 0.0))
            cnt += 1
            until = time.time() + LOCKOUT_SEC if cnt >= MAX_PIN_FAILS else 0.0
            self._fails[client_key] = (cnt, until)
            return max(0, MAX_PIN_FAILS - cnt)

    def clear_fails(self, client_key: str) -> None:
        with self._lock:
            self._fails.pop(client_key, None)

    def create(self, slug: str) -> str:
        tok = secrets.token_urlsafe(32)
        with self._lock:
            self._sessions[tok] = (slug, time.time() + SESSION_TTL_SEC)
        return tok

    def validate(self, tok: str, slug: str) -> bool:
        if not tok:
            return False
        with self._lock:
            item = self._sessions.get(tok)
            if not item:
                return False
            s_slug, exp = item
            if exp < time.time():
                self._sessions.pop(tok, None)
                return False
            if s_slug != slug:
                return False
            self._sessions[tok] = (s_slug, time.time() + SESSION_TTL_SEC)
            return True

    def revoke(self, tok: str) -> None:
        with self._lock:
            self._sessions.pop(tok, None)


class PortalHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, server_address, handler_cls, on_event: Optional[Callable[[str, str], None]] = None):
        super().__init__(server_address, handler_cls)
        self.sessions = _SessionStore()
        self.on_event = on_event


def _make_handler():
    class Handler(BaseHTTPRequestHandler):
        server: PortalHTTPServer

        def log_message(self, format: str, *args: Any) -> None:
            return  # silence stdout spam

        def _client_ip(self) -> str:
            cf = self.headers.get("CF-Connecting-IP")
            if cf:
                return cf.strip()
            return self.client_address[0] if self.client_address else "unknown"

        def _cookie_name(self, slug: str) -> str:
            import hashlib
            safe = "".join(ch for ch in slug if ch.isalnum() or ch == "_")[:18] or "portal"
            tag = hashlib.sha1(str(slug).encode("utf-8")).hexdigest()[:6]
            return f"thaanvi_cp_{safe}_{tag}"

        def _send_closed_html(self, proj: Dict[str, Any]) -> None:
            safe_t = html.escape(str(proj.get("event_title") or proj.get("slug") or "Album Preview"))
            safe_s = html.escape(str(proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME))
            self._send_html(
                403,
                f"<!doctype html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
                f"<title>{safe_t} — Preview Closed</title></head>"
                "<body style='background:#0b0d12;color:#f1f5f9;font-family:Segoe UI,sans-serif;display:flex;align-items:center;justify-content:center;min-height:95vh;margin:0;text-align:center;padding:24px'>"
                "<div style='max-width:440px;padding:30px 24px;border-radius:16px;background:#121622;border:1px solid #2d354b'>"
                f"<div style='color:#f5c542;font-size:11px;letter-spacing:2px;font-weight:800'>{safe_s}</div>"
                f"<h2 style='margin:10px 0 8px'>🔒 Preview Link Closed</h2>"
                f"<p style='color:#cbd5e1;font-weight:700'>{safe_t}</p>"
                "<p style='color:#94a3b8;font-size:14px;line-height:1.5'>This album preview link has been closed by the studio.<br>"
                "இந்த ஆல்பம் பிரிவியூ லிங்க் ஸ்டுடியோவால் மூடப்பட்டுள்ளது.</p></div></body></html>",
            )

        def _get_session_token(self, slug: str) -> str:
            raw = self.headers.get("Cookie")
            if not raw:
                return ""
            jar = cookies.SimpleCookie()
            try:
                jar.load(raw)
            except Exception:
                return ""
            morsel = jar.get(self._cookie_name(slug))
            return morsel.value if morsel else ""

        def _is_authed(self, slug: str) -> bool:
            return self.server.sessions.validate(self._get_session_token(slug), slug)

        def _sec_headers(self, content_type: str, no_cache: bool = True, set_cookie: str = "") -> None:
            self.send_header("Content-Type", content_type)
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header("Referrer-Policy", "no-referrer")
            self.send_header("Permissions-Policy", "camera=(), microphone=(self), geolocation=()")
            if no_cache:
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, private, max-age=0")
                self.send_header("Pragma", "no-cache")
            if set_cookie:
                self.send_header("Set-Cookie", set_cookie)

        def _send_json(self, status: int, data: Dict[str, Any], set_cookie: str = "") -> None:
            body = json.dumps(data, ensure_ascii=False).encode("utf-8")
            self.send_response(status)
            self._sec_headers("application/json; charset=utf-8", no_cache=True, set_cookie=set_cookie)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _send_html(self, status: int, html_text: str) -> None:
            body = html_text.encode("utf-8")
            self.send_response(status)
            self._sec_headers("text/html; charset=utf-8", no_cache=True)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _read_json(self) -> Optional[Dict[str, Any]]:
            try:
                length = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                return None
            if length < 0 or length > MAX_JSON_BODY:
                return None
            raw = self.rfile.read(length) if length > 0 else b"{}"
            try:
                data = json.loads(raw.decode("utf-8"))
                return data if isinstance(data, dict) else None
            except Exception:
                return None

        def _notify(self, event: str, slug: str) -> None:
            if self.server.on_event:
                try:
                    self.server.on_event(event, slug)
                except Exception:
                    pass

        def _parse_route(self) -> Tuple[str, str]:
            parsed = urllib.parse.urlparse(self.path)
            return parsed.path.rstrip("/") or "/", parsed.query

        def do_GET(self) -> None:
            path, _qs = self._parse_route()
            if path in ("/", "/health"):
                if path == "/health":
                    self._send_json(200, {"ok": True, "service": "thaanvi-client-portal"})
                    return
                self._send_html(
                    200,
                    "<!doctype html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
                    "<title>THAANVI Client Portal</title></head>"
                    "<body style='background:#0b0d12;color:#f1f5f9;font-family:Segoe UI,sans-serif;display:flex;align-items:center;justify-content:center;min-height:95vh;margin:0;text-align:center'>"
                    "<div><div style='color:#f5c542;font-size:12px;letter-spacing:2px;font-weight:700'>THAANVI ALBUM STUDIO</div>"
                    "<h2 style='margin:8px 0'>Client Proofing Portal is Live</h2>"
                    "<p style='color:#94a3b8;font-size:14px'>Please open your personal album link shared by your studio.</p></div></body></html>",
                )
                return

            parts = [p for p in path.split("/") if p]
            # GET /c/<slug>
            if len(parts) == 2 and parts[0] == "c":
                slug = urllib.parse.unquote(parts[1])
                proj = storage.get_project(slug)
                if not proj:
                    self._send_html(
                        404,
                        "<!doctype html><html><body style='background:#0b0d12;color:#f87171;font-family:Segoe UI,sans-serif;text-align:center;padding:60px'>"
                        "<h2>Album Link Not Found</h2><p style='color:#94a3b8'>Please check the link shared by your studio.</p></body></html>",
                    )
                    return
                if proj.get("local_closed"):
                    self._send_closed_html(proj)
                    return
                real_slug = proj["slug"]
                tpl_name = "portal.html" if self._is_authed(real_slug) else "pin_gate.html"
                tpl = _load_template(tpl_name)
                rendered = (
                    tpl.replace("{{EVENT_TITLE}}", html.escape(proj["event_title"]))
                    .replace("{{STUDIO_NAME}}", html.escape(proj["studio_name"]))
                    .replace("{{SLUG_JSON}}", json.dumps(real_slug))
                )
                self._send_html(200, rendered)
                return

            # Block ALL /api/c/<slug>/* endpoints if that specific project's local link was closed
            if len(parts) >= 3 and parts[0] == "api" and parts[1] == "c":
                _chk_proj = storage.get_project(urllib.parse.unquote(parts[2]))
                if _chk_proj and _chk_proj.get("local_closed"):
                    self._send_json(403, {"ok": False, "error": "This album preview link has been closed by the studio."})
                    return

            # GET /api/c/<slug>/status
            if len(parts) == 4 and parts[0] == "api" and parts[1] == "c" and parts[3] == "status":
                slug = urllib.parse.unquote(parts[2])
                proj = storage.get_project(slug)
                if not proj:
                    self._send_json(404, {"ok": False, "error": "Not found"})
                    return
                if not self._is_authed(proj["slug"]):
                    self._send_json(401, {"ok": False, "error": "PIN required"})
                    return
                sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
                cover_info = storage.find_cover_sheet(proj.get("output_dir") or "")
                safe_sheets = [
                    {
                        "index": s["index"],
                        "sheet_no": s["sheet_no"],
                        "label": s["label"],
                        "v": s["v"],
                    }
                    for s in sheets
                ]
                safe_cover = (
                    {
                        "has_cover": True,
                        "filename": cover_info["filename"],
                        "v": cover_info["v"],
                    }
                    if cover_info else {"has_cover": False}
                )
                safe_proj = {
                    "slug": proj["slug"],
                    "client_name": proj["client_name"],
                    "event_title": proj["event_title"],
                    "studio_name": proj["studio_name"],
                    "target_sheets": proj["target_sheets"],
                    "stage": proj["stage"],
                    "allow_upload": bool(proj.get("allow_upload", True)),
                    "allow_approval": bool(proj.get("allow_approval", True)),
                    "allow_screenshot": bool(proj.get("allow_screenshot", False)),
                    "approved": bool(proj.get("approved", False)),
                    "approved_at": proj.get("approved_at", ""),
                }
                self._send_json(200, {
                    "ok": True,
                    "project": safe_proj,
                    "cover": safe_cover,
                    "sheets": safe_sheets,
                    "comments": proj.get("comments") or [],
                    "uploaded_count": storage.count_uploaded_photos(proj.get("upload_dir") or ""),
                })
                return

            # GET /api/c/<slug>/cover/<front|back>  (Right half=front pad, Left half=back pad)
            if len(parts) == 5 and parts[0] == "api" and parts[1] == "c" and parts[3] == "cover":
                slug = urllib.parse.unquote(parts[2])
                side = parts[4].lower()
                if side not in ("front", "back"):
                    self._send_json(400, {"ok": False, "error": "Invalid cover side"})
                    return
                proj = storage.get_project(slug)
                if not proj:
                    self._send_json(404, {"ok": False, "error": "Not found"})
                    return
                if not self._is_authed(proj["slug"]):
                    self._send_json(401, {"ok": False, "error": "PIN required"})
                    return
                cover_info = storage.find_cover_sheet(proj.get("output_dir") or "")
                if not cover_info:
                    self._send_json(404, {"ok": False, "error": "No cover image found"})
                    return
                wm_on = bool(proj.get("watermark_enabled", False))
                cov_path = watermark.render_cover_half_preview(
                    cover_info["path"], side, proj["studio_name"], enabled=wm_on,
                )
                if not cov_path or not os.path.isfile(cov_path):
                    self._send_json(500, {"ok": False, "error": "Cover preview generation failed"})
                    return
                with open(cov_path, "rb") as fh:
                    blob = fh.read()
                self.send_response(200)
                self._sec_headers("image/jpeg", no_cache=True)
                self.send_header("Content-Disposition", "inline")
                self.send_header("Content-Length", str(len(blob)))
                self.end_headers()
                self.wfile.write(blob)
                return

            # GET /api/c/<slug>/sheet/<index>
            if len(parts) == 5 and parts[0] == "api" and parts[1] == "c" and parts[3] == "sheet":
                slug = urllib.parse.unquote(parts[2])
                proj = storage.get_project(slug)
                if not proj:
                    self._send_json(404, {"ok": False, "error": "Not found"})
                    return
                if not self._is_authed(proj["slug"]):
                    self._send_json(401, {"ok": False, "error": "PIN required"})
                    return
                try:
                    idx = int(parts[4])
                except ValueError:
                    self._send_json(400, {"ok": False, "error": "Invalid sheet index"})
                    return
                sheet = storage.resolve_safe_sheet(proj, idx)
                if not sheet:
                    self._send_json(404, {"ok": False, "error": "Sheet not found"})
                    return
                wm_on = bool(proj.get("watermark_enabled", False))
                wm_path = watermark.render_watermarked_preview(sheet["path"], proj["studio_name"], enabled=wm_on)
                if not wm_path or not os.path.isfile(wm_path):
                    self._send_json(500, {"ok": False, "error": "Preview generation failed"})
                    return
                with open(wm_path, "rb") as fh:
                    blob = fh.read()
                self.send_response(200)
                self._sec_headers("image/jpeg", no_cache=True)
                self.send_header("Content-Disposition", "inline")
                self.send_header("Content-Length", str(len(blob)))
                self.end_headers()
                self.wfile.write(blob)
                return

            # GET /api/c/<slug>/voice/<sheet_label>/<filename>
            if len(parts) == 6 and parts[0] == "api" and parts[1] == "c" and parts[3] == "voice":
                slug = urllib.parse.unquote(parts[2])
                sheet_lbl = urllib.parse.unquote(parts[4])
                fname = urllib.parse.unquote(parts[5])
                proj = storage.get_project(slug)
                if not proj:
                    self._send_json(404, {"ok": False, "error": "Not found"})
                    return
                if not self._is_authed(proj["slug"]):
                    self._send_json(401, {"ok": False, "error": "PIN required"})
                    return
                vpath = storage.resolve_safe_voice_file(proj, sheet_lbl, fname)
                if not vpath:
                    self._send_json(404, {"ok": False, "error": "Voice note not found"})
                    return
                ext = os.path.splitext(vpath)[1].lower()
                mime_map = {
                    ".webm": "audio/webm",
                    ".ogg": "audio/ogg",
                    ".opus": "audio/ogg",
                    ".mp3": "audio/mpeg",
                    ".m4a": "audio/mp4",
                    ".mp4": "audio/mp4",
                    ".wav": "audio/wav",
                    ".aac": "audio/aac",
                    ".3gp": "audio/3gpp",
                }
                ctype = mime_map.get(ext, "application/octet-stream")
                with open(vpath, "rb") as fh:
                    blob = fh.read()
                total = len(blob)
                range_hdr = self.headers.get("Range") or ""
                if range_hdr.startswith("bytes="):
                    try:
                        rng = range_hdr[6:].split(",")[0].strip()
                        start_s, end_s = rng.split("-", 1)
                        start = int(start_s) if start_s else 0
                        end = int(end_s) if end_s else (total - 1)
                        start = max(0, min(total - 1, start))
                        end = max(start, min(total - 1, end))
                        chunk = blob[start : end + 1]
                        self.send_response(206)
                        self._sec_headers(ctype, no_cache=True)
                        self.send_header("Accept-Ranges", "bytes")
                        self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
                        self.send_header("Content-Length", str(len(chunk)))
                        self.end_headers()
                        self.wfile.write(chunk)
                        return
                    except Exception:
                        pass
                self.send_response(200)
                self._sec_headers(ctype, no_cache=True)
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Content-Length", str(total))
                self.end_headers()
                self.wfile.write(blob)
                return

            self._send_json(404, {"ok": False, "error": "Endpoint not found"})

        def do_POST(self) -> None:
            path, _qs = self._parse_route()
            parts = [p for p in path.split("/") if p]
            if not (len(parts) == 4 and parts[0] == "api" and parts[1] == "c"):
                self._send_json(404, {"ok": False, "error": "Endpoint not found"})
                return

            slug = urllib.parse.unquote(parts[2])
            action = parts[3]
            proj = storage.get_project(slug)
            if not proj:
                self._send_json(404, {"ok": False, "error": "Project not found"})
                return
            real_slug = proj["slug"]
            if proj.get("local_closed") and action != "logout":
                self._send_json(403, {"ok": False, "error": "This album preview link has been closed by the studio."})
                return

            if action == "login":
                lock_key = f"{self._client_ip()}|{real_slug}"
                wait = self.server.sessions.is_locked_out(lock_key)
                if wait > 0:
                    self._send_json(429, {"ok": False, "error": f"Too many attempts. Try again in {wait}s."})
                    return
                data = self._read_json()
                if not data:
                    self._send_json(400, {"ok": False, "error": "Invalid JSON"})
                    return
                submitted = "".join(ch for ch in str(data.get("pin") or "") if ch.isdigit())
                expected = str(proj.get("pin") or "")
                if not expected or not hmac.compare_digest(submitted, expected):
                    rem = self.server.sessions.record_fail(lock_key)
                    msg = f"Incorrect PIN ({rem} attempts left)." if rem > 0 else "Locked for 3 minutes due to repeated failed attempts."
                    self._send_json(403, {"ok": False, "error": msg})
                    return
                self.server.sessions.clear_fails(lock_key)
                tok = self.server.sessions.create(real_slug)
                ck = f"{self._cookie_name(real_slug)}={tok}; Path=/; HttpOnly; SameSite=Lax; Max-Age={SESSION_TTL_SEC}"
                self._send_json(200, {"ok": True}, set_cookie=ck)
                return

            if action == "logout":
                self.server.sessions.revoke(self._get_session_token(real_slug))
                ck = f"{self._cookie_name(real_slug)}=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0"
                self._send_json(200, {"ok": True}, set_cookie=ck)
                return

            # All actions below require valid PIN session!
            if not self._is_authed(real_slug):
                self._send_json(401, {"ok": False, "error": "PIN required"})
                return

            if action == "upload":
                sheet_tag = urllib.parse.unquote(self.headers.get("X-Sheet-Label") or "").strip()
                upload_kind = str(self.headers.get("X-Upload-Kind") or "").strip().lower()
                raw_name = urllib.parse.unquote(self.headers.get("X-Filename") or ("voice.webm" if upload_kind == "voice" else "photo.jpg"))
                is_voice = (upload_kind == "voice") or (bool(sheet_tag) and storage.is_audio_filename(raw_name))
                is_correction_upload = bool(sheet_tag) or is_voice
                if is_voice and not sheet_tag:
                    sheet_tag = "General"
                if (not is_correction_upload) and (not proj.get("allow_upload", True)):
                    self._send_json(403, {"ok": False, "error": "Photo uploads are currently disabled."})
                    return
                if is_correction_upload:
                    upload_dir = storage.correction_upload_dir(proj, sheet_tag)
                else:
                    upload_dir = str(proj.get("upload_dir") or "").strip()
                if not upload_dir:
                    self._send_json(400, {"ok": False, "error": "Studio upload folder is not configured yet."})
                    return
                try:
                    length = int(self.headers.get("Content-Length") or 0)
                except ValueError:
                    length = 0
                if length <= 0 or length > MAX_UPLOAD_BYTES:
                    self._send_json(400, {"ok": False, "error": "File is empty or exceeds 45 MB limit."})
                    return
                try:
                    dest_path = storage.unique_upload_path(upload_dir, raw_name, allow_audio=is_voice)
                except ValueError:
                    self._send_json(400, {"ok": False, "error": "Invalid filename."})
                    return
                tmp_path = dest_path + ".part"
                remaining = length
                try:
                    with open(tmp_path, "wb") as out:
                        while remaining > 0:
                            chunk = self.rfile.read(min(65536, remaining))
                            if not chunk:
                                break
                            out.write(chunk)
                            remaining -= len(chunk)
                    if remaining != 0:
                        raise IOError("Incomplete upload")
                    os.replace(tmp_path, dest_path)
                except Exception:
                    try:
                        if os.path.exists(tmp_path):
                            os.remove(tmp_path)
                    except OSError:
                        pass
                    self._send_json(500, {"ok": False, "error": "Upload failed while saving."})
                    return
                self._notify("voice" if is_voice else "upload", real_slug)
                self._send_json(200, {
                    "ok": True,
                    "filename": os.path.basename(dest_path),
                    "sheet_label": sheet_tag,
                    "kind": "voice" if is_voice else "photo",
                })
                return

            if action == "comment":
                data = self._read_json()
                if not data:
                    self._send_json(400, {"ok": False, "error": "Invalid JSON"})
                    return
                sheet_label = str(data.get("sheet_label") or "General")
                text = str(data.get("text") or "").strip()
                attachments = data.get("attachments") if isinstance(data.get("attachments"), list) else []
                voice_notes = data.get("voice_notes") if isinstance(data.get("voice_notes"), list) else []
                if not text and not attachments and not voice_notes:
                    self._send_json(400, {"ok": False, "error": "Please enter a correction comment, record a voice message, or attach photo(s)."})
                    return
                cmt = storage.add_comment(real_slug, sheet_label, text, attached_files=attachments, voice_notes=voice_notes)
                if not cmt:
                    self._send_json(500, {"ok": False, "error": "Could not save comment."})
                    return
                self._notify("voice_comment" if cmt.get("voice_notes") else "comment", real_slug)
                self._send_json(200, {"ok": True, "comment": cmt})
                return

            if action == "approve":
                if not proj.get("allow_approval", True):
                    self._send_json(403, {"ok": False, "error": "Approval is currently disabled."})
                    return
                data = self._read_json() or {}
                note = str(data.get("note") or "")
                updated = storage.approve_project(real_slug, note=note)
                if not updated:
                    self._send_json(500, {"ok": False, "error": "Approval failed."})
                    return
                self._notify("approve", real_slug)
                self._send_json(200, {"ok": True, "approved_at": updated.get("approved_at", "")})
                return

            self._send_json(404, {"ok": False, "error": "Unknown action"})

    return Handler


class PortalServerManager:
    """Singleton-friendly controller for starting/stopping the HTTP portal server."""

    def __init__(self) -> None:
        self._server: Optional[PortalHTTPServer] = None
        self._thread: Optional[threading.Thread] = None
        self._port: int = 8780
        self._lock = threading.RLock()

    @property
    def port(self) -> int:
        with self._lock:
            return self._port

    def is_running(self) -> bool:
        with self._lock:
            return self._server is not None and self._thread is not None and self._thread.is_alive()

    def start(self, port: int = 8780, host: str = "0.0.0.0", on_event: Optional[Callable[[str, str], None]] = None) -> int:
        with self._lock:
            if self.is_running():
                return self._port
            self._port = int(port)
            srv = PortalHTTPServer((host, self._port), _make_handler(), on_event=on_event)
            self._port = int(srv.server_address[1])
            self._server = srv
            th = threading.Thread(target=srv.serve_forever, daemon=True)
            self._thread = th
            th.start()
            return self._port

    def stop(self) -> None:
        with self._lock:
            srv = self._server
            self._server = None
            self._thread = None
        if srv is not None:
            try:
                srv.shutdown()
            except Exception:
                pass
            try:
                srv.server_close()
            except Exception:
                pass
