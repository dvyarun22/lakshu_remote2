"""Persistent storage, live sheet scanning, comments, approvals, and safe paths for Client Portal.

All state is stored strictly inside `client_portal/_state/projects.json`.
Never writes JSON, cache, or temporary files into the studio's Output Sheets Folder.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import threading
import time
from typing import Any, Dict, List, Optional, Tuple

import app_paths as _ap

PORTAL_DIR = os.path.join(_ap.get_user_data_dir(), "client_portal") if _ap.is_frozen() else os.path.dirname(os.path.abspath(__file__))
STATE_DIR = os.path.join(PORTAL_DIR, "_state")
CACHE_DIR = os.path.join(PORTAL_DIR, "_cache")
PROJECTS_FILE = os.path.join(STATE_DIR, "projects.json")

DEFAULT_STUDIO_NAME = "Lakshu Trendz Cinematography"

STAGES = [
    "Photos Received",
    "Designing",
    "Client Correction",
    "Final Print Ready",
    "Delivered",
]

SHEET_EXTS = {".jpg", ".jpeg"}
UPLOAD_EXTS = {".jpg", ".jpeg", ".png", ".tif", ".tiff", ".webp", ".heic", ".heif", ".bmp"}
AUDIO_EXTS = {".webm", ".ogg", ".opus", ".mp3", ".m4a", ".wav", ".aac", ".3gp", ".mp4"}

_LOCK = threading.RLock()


def _ensure_dirs() -> None:
    os.makedirs(STATE_DIR, exist_ok=True)
    os.makedirs(CACHE_DIR, exist_ok=True)


def now_iso() -> str:
    return time.strftime("%Y-%m-%d %H:%M:%S")


def slugify(text: str) -> str:
    s = re.sub(r"[^a-zA-Z0-9]+", "-", str(text or "").strip().lower()).strip("-")
    s = re.sub(r"-{2,}", "-", s)
    return s[:48] or f"client-{secrets.token_hex(2)}"


def generate_unique_slug(
    title_or_slug: str,
    existing_slugs: Any = None,
    *,
    always_suffix: bool = False,
) -> str:
    """Generate a guaranteed-unique permanent project slug that never collides with existing projects."""
    base = slugify(title_or_slug)
    if existing_slugs is None:
        taken = set()
    elif isinstance(existing_slugs, dict):
        taken = {str(k).lower() for k in existing_slugs.keys()}
    else:
        taken = {str(k).lower() for k in existing_slugs}
    if not always_suffix and base.lower() not in taken:
        return base
    stamp = time.strftime("%Y%m%d")
    short_base = base[:30].rstrip("-") or "album"
    for _ in range(50):
        cand = f"{short_base}-{stamp}-{secrets.token_hex(2)}"
        if cand.lower() not in taken:
            return cand
    return f"{short_base}-{stamp}-{secrets.token_hex(4)}"


def generate_pin() -> str:
    return f"{secrets.randbelow(9000) + 1000}"


def natural_key(name: str) -> List[Any]:
    return [int(p) if p.isdigit() else p.lower() for p in re.split(r"(\d+)", str(name))]


def is_audio_filename(name: str) -> bool:
    return os.path.splitext(str(name or "").strip())[1].lower() in AUDIO_EXTS


def sanitize_filename(raw: str, allow_audio: bool = False) -> str:
    base = os.path.basename(str(raw or "").replace("\\", "/"))
    base = re.sub(r'[\x00-\x1f<>:"/\\|?*]+', "_", base).strip(" .")
    if not base:
        return "voice.webm" if allow_audio else "photo.jpg"
    stem, ext = os.path.splitext(base)
    stem = stem[:80].strip(" ._") or ("voice" if allow_audio else "photo")
    ext = ext.lower()
    if allow_audio and ext in AUDIO_EXTS:
        return stem + ext
    if ext not in UPLOAD_EXTS:
        ext = ".webm" if allow_audio else ".jpg"
    return stem + ext


def unique_upload_path(upload_dir: str, raw_filename: str, allow_audio: bool = False) -> str:
    os.makedirs(upload_dir, exist_ok=True)
    safe = sanitize_filename(raw_filename, allow_audio=allow_audio)
    stem, ext = os.path.splitext(safe)
    candidate = os.path.join(upload_dir, safe)
    counter = 1
    while os.path.exists(candidate):
        candidate = os.path.join(upload_dir, f"{stem}_{counter}{ext}")
        counter += 1
    real_root = os.path.realpath(upload_dir)
    real_cand = os.path.realpath(candidate)
    if os.path.commonpath([real_root, real_cand]) != real_root:
        raise ValueError("Unsafe upload path")
    return candidate


def _atomic_write_json(path: str, payload: Dict[str, Any]) -> bool:
    _ensure_dirs()
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, indent=2, ensure_ascii=False)
            fh.flush()
            try:
                os.fsync(fh.fileno())
            except OSError:
                pass
        for _ in range(8):
            try:
                os.replace(tmp, path)
                return True
            except PermissionError:
                time.sleep(0.08)
        return False
    except Exception:
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except OSError:
            pass
        return False


def _read_db() -> Dict[str, Any]:
    _ensure_dirs()
    if not os.path.isfile(PROJECTS_FILE):
        return {"version": 1, "projects": {}, "settings": {"port": 8780, "last_tunnel_url": ""}}
    try:
        with open(PROJECTS_FILE, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        if not isinstance(data, dict):
            raise ValueError("Invalid DB")
        data.setdefault("projects", {})
        data.setdefault("settings", {"port": 8780, "last_tunnel_url": ""})
        return data
    except Exception:
        return {"version": 1, "projects": {}, "settings": {"port": 8780, "last_tunnel_url": ""}}


def _write_db(data: Dict[str, Any]) -> bool:
    return _atomic_write_json(PROJECTS_FILE, data)


def get_settings() -> Dict[str, Any]:
    with _LOCK:
        return dict(_read_db().get("settings") or {"port": 8780, "last_tunnel_url": ""})


def update_settings(**kwargs: Any) -> Dict[str, Any]:
    with _LOCK:
        db = _read_db()
        st = dict(db.get("settings") or {})
        st.update(kwargs)
        db["settings"] = st
        _write_db(db)
        return st


def list_projects() -> List[Dict[str, Any]]:
    with _LOCK:
        projs = list((_read_db().get("projects") or {}).values())
        projs.sort(key=lambda p: str(p.get("updated_at") or p.get("created_at") or ""), reverse=True)
        return [dict(p) for p in projs]


def get_project(slug: str) -> Optional[Dict[str, Any]]:
    key = slugify(slug)
    with _LOCK:
        db = _read_db()
        raw = (db.get("projects") or {}).get(slug) or (db.get("projects") or {}).get(key)
        return dict(raw) if isinstance(raw, dict) else None


def save_project(project: Dict[str, Any], original_slug: str = "") -> Dict[str, Any]:
    """Create or update a client project cleanly — NEVER silently overwrites an existing project."""
    with _LOCK:
        db = _read_db()
        projects = db.setdefault("projects", {})

        raw_slug = str(project.get("slug") or "").strip()
        if not raw_slug:
            raw_slug = slugify(project.get("event_title") or project.get("client_name") or "")
        else:
            raw_slug = slugify(raw_slug)

        # Case-insensitive slug check so "Puberty" and "puberty" never collide
        lower_map = {k.lower(): k for k in projects.keys()}
        creating_new = not original_slug or original_slug not in projects
        if creating_new:
            if raw_slug.lower() in lower_map:
                raw_slug = generate_unique_slug(raw_slug, projects, always_suffix=True)
            old_rec: Dict[str, Any] = {}
        elif original_slug != raw_slug:
            if raw_slug.lower() in lower_map and lower_map[raw_slug.lower()] != original_slug:
                raw_slug = generate_unique_slug(raw_slug, projects, always_suffix=True)
            old_rec = projects.pop(original_slug)
        else:
            old_rec = projects.get(raw_slug) or {}

        pin_digits = re.sub(r"\D+", "", str(project.get("pin") or ""))
        if len(pin_digits) < 4:
            pin_digits = old_rec.get("pin") or generate_pin()
        pin_digits = pin_digits[:6]

        try:
            target_sheets = max(1, min(500, int(project.get("target_sheets") or 40)))
        except (TypeError, ValueError):
            target_sheets = 40

        stage = str(project.get("stage") or "Designing")
        if stage not in STAGES:
            stage = "Designing"

        now = now_iso()
        proj_id = str(old_rec.get("project_id") or project.get("project_id") or f"{raw_slug}-{secrets.token_hex(3)}")
        rec: Dict[str, Any] = {
            "project_id": proj_id,
            "slug": raw_slug,
            "client_name": str(project.get("client_name") or "").strip(),
            "event_title": str(project.get("event_title") or project.get("client_name") or "Album Project").strip(),
            "studio_name": str(project.get("studio_name") or DEFAULT_STUDIO_NAME).strip() or DEFAULT_STUDIO_NAME,
            "pin": pin_digits,
            "upload_dir": str(project.get("upload_dir") or "").strip(),
            "output_dir": str(project.get("output_dir") or "").strip(),
            "target_sheets": target_sheets,
            "stage": stage,
            "allow_upload": bool(project.get("allow_upload", True)),
            "allow_approval": bool(project.get("allow_approval", True)),
            "allow_screenshot": bool(project.get("allow_screenshot", False)),
            "watermark_enabled": bool(project.get("watermark_enabled", False)),
            "whatsapp_number": re.sub(r"\D+", "", str(project.get("whatsapp_number") or ""))[:15],
            "video_path": str(project.get("video_path", old_rec.get("video_path", ""))).strip(),
            "local_closed": bool(project.get("local_closed", old_rec.get("local_closed", False))),
            "local_closed_at": str(project.get("local_closed_at", old_rec.get("local_closed_at", ""))).strip(),
            "cloud_published": bool(old_rec.get("cloud_published", False)) if creating_new else bool(project.get("cloud_published", old_rec.get("cloud_published", False))),
            "cloud_url": "" if creating_new else str(project.get("cloud_url", old_rec.get("cloud_url", ""))).strip(),
            "cloud_sheet_hashes": {} if creating_new else dict(project.get("cloud_sheet_hashes", old_rec.get("cloud_sheet_hashes", {})) or {}),
            "cloud_published_at": "" if creating_new else str(project.get("cloud_published_at", old_rec.get("cloud_published_at", ""))).strip(),
            "cloud_closed_at": "" if creating_new else str(project.get("cloud_closed_at", old_rec.get("cloud_closed_at", ""))).strip(),
            "comments": [] if creating_new else list(old_rec.get("comments") or project.get("comments") or []),
            "approved": False if creating_new else bool(project.get("approved", old_rec.get("approved", False))),
            "approved_at": "" if creating_new else str(project.get("approved_at", old_rec.get("approved_at", ""))),
            "approved_note": "" if creating_new else str(project.get("approved_note", old_rec.get("approved_note", ""))),
            "created_at": str(old_rec.get("created_at") or now),
            "updated_at": now,
        }
        projects[raw_slug] = rec
        _write_db(db)
        return dict(rec)


def set_project_local_active(slug: str, active: bool) -> Optional[Dict[str, Any]]:
    """Stop (active=False) or re-open (active=True) ONE project's local/normal link without affecting others."""
    with _LOCK:
        db = _read_db()
        proj = (db.get("projects") or {}).get(slug)
        if not isinstance(proj, dict):
            return None
        proj["local_closed"] = not bool(active)
        proj["local_closed_at"] = "" if active else now_iso()
        proj["updated_at"] = now_iso()
        _write_db(db)
        return dict(proj)


def update_cloud_state(slug: str, **kwargs: Any) -> Optional[Dict[str, Any]]:
    with _LOCK:
        db = _read_db()
        proj = (db.get("projects") or {}).get(slug)
        if not isinstance(proj, dict):
            return None
        for k in ("cloud_published", "cloud_url", "cloud_sheet_hashes", "cloud_published_at", "cloud_closed_at"):
            if k in kwargs:
                proj[k] = kwargs[k]
        proj["updated_at"] = now_iso()
        _write_db(db)
        return dict(proj)


def delete_project(slug: str) -> bool:
    with _LOCK:
        db = _read_db()
        projects = db.get("projects") or {}
        if slug in projects:
            projects.pop(slug)
            _write_db(db)
            return True
        return False


_COVER_STEM_RE = re.compile(
    r"^(?:0{1,3}[\s_-]*)?(?:album[\s_-]*)?(?:front[\s_-]*)?(?:cover|pad)(?:[\s_-]*page)?$|^0{2,3}$",
    re.IGNORECASE,
)


def is_cover_filename(filename: str) -> bool:
    stem = os.path.splitext(os.path.basename(str(filename or "")))[0].strip()
    return bool(_COVER_STEM_RE.match(stem))


def find_cover_sheet(output_dir: str) -> Optional[Dict[str, Any]]:
    """Find the album `cover` JPEG (12x36 spread split into Right=Front Pad, Left=Back Pad)."""
    if not output_dir or not os.path.isdir(output_dir):
        return None
    real_root = os.path.realpath(output_dir)
    matches: List[Tuple[int, str, str, int, int]] = []
    try:
        for entry in os.listdir(output_dir):
            ext = os.path.splitext(entry)[1].lower()
            if ext not in SHEET_EXTS:
                continue
            if not is_cover_filename(entry):
                continue
            full = os.path.join(output_dir, entry)
            if not os.path.isfile(full):
                continue
            real_f = os.path.realpath(full)
            if os.path.commonpath([real_root, real_f]) != real_root:
                continue
            try:
                st = os.stat(full)
            except OSError:
                continue
            stem_low = os.path.splitext(entry)[0].lower()
            # Prefer exact "cover" over "000"
            prio = 0 if "cover" in stem_low else (1 if "pad" in stem_low else 2)
            matches.append((prio, entry, full, int(st.st_size), int(st.st_mtime)))
    except OSError:
        return None
    if not matches:
        return None
    matches.sort(key=lambda item: (item[0], natural_key(item[1])))
    _prio, fname, fpath, fsize, fmtime = matches[0]
    return {
        "filename": fname,
        "path": fpath,
        "size": fsize,
        "mtime": fmtime,
        "v": f"{fsize}_{fmtime}",
    }


def scan_output_sheets(output_dir: str, include_cover: bool = False) -> List[Dict[str, Any]]:
    """Dynamically list finished album JPEG inside spreads in natural order (cover separated by default)."""
    if not output_dir or not os.path.isdir(output_dir):
        return []
    cover_info = None if include_cover else find_cover_sheet(output_dir)
    cover_norm = os.path.normcase(os.path.abspath(cover_info["path"])) if cover_info else ""
    real_root = os.path.realpath(output_dir)
    found: List[Tuple[str, str, int, int]] = []
    try:
        for entry in os.listdir(output_dir):
            ext = os.path.splitext(entry)[1].lower()
            if ext not in SHEET_EXTS:
                continue
            full = os.path.join(output_dir, entry)
            if not os.path.isfile(full):
                continue
            if cover_norm and os.path.normcase(os.path.abspath(full)) == cover_norm:
                continue
            real_f = os.path.realpath(full)
            if os.path.commonpath([real_root, real_f]) != real_root:
                continue
            try:
                st = os.stat(full)
            except OSError:
                continue
            found.append((entry, full, int(st.st_size), int(st.st_mtime)))
    except OSError:
        return []

    found.sort(key=lambda item: natural_key(item[0]))
    sheets: List[Dict[str, Any]] = []
    for idx, (fname, fpath, fsize, fmtime) in enumerate(found, start=1):
        stem_low = os.path.splitext(fname)[0].lower()
        is_cover = is_cover_filename(fname)
        m = re.search(r"(\d+)", stem_low)
        num_label = "COVER" if is_cover else (m.group(1).zfill(2) if m else f"{idx:02d}")
        sheets.append({
            "index": idx,
            "sheet_no": num_label,
            "label": "Cover" if is_cover else f"Sheet {num_label}",
            "is_cover": is_cover,
            "filename": fname,
            "path": fpath,
            "size": fsize,
            "mtime": fmtime,
            "v": f"{fsize}_{fmtime}",
        })
    return sheets


def resolve_safe_sheet(project: Dict[str, Any], index_1based: int) -> Optional[Dict[str, Any]]:
    sheets = scan_output_sheets(str(project.get("output_dir") or ""))
    if 1 <= index_1based <= len(sheets):
        return sheets[index_1based - 1]
    return None


def count_uploaded_photos(upload_dir: str) -> int:
    if not upload_dir or not os.path.isdir(upload_dir):
        return 0
    cnt = 0
    try:
        for entry in os.listdir(upload_dir):
            ext = os.path.splitext(entry)[1].lower()
            if ext in UPLOAD_EXTS and os.path.isfile(os.path.join(upload_dir, entry)):
                cnt += 1
    except OSError:
        return 0
    return cnt


def _normalize_voice_notes(raw_notes: Optional[List[Any]]) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for item in (raw_notes or [])[:10]:
        if isinstance(item, dict):
            fn = os.path.basename(str(item.get("filename") or "").replace("\\", "/")).strip()
            if not fn or not is_audio_filename(fn):
                continue
            try:
                dur = max(0, min(3600, int(round(float(item.get("duration") or 0)))))
            except (TypeError, ValueError):
                dur = 0
            out.append({"filename": fn, "duration": dur})
        elif isinstance(item, str):
            fn = os.path.basename(item.replace("\\", "/")).strip()
            if fn and is_audio_filename(fn):
                out.append({"filename": fn, "duration": 0})
    return out


def format_duration(seconds: Any) -> str:
    try:
        total = max(0, int(round(float(seconds or 0))))
    except (TypeError, ValueError):
        total = 0
    return f"{total // 60}:{total % 60:02d}"


def resolve_safe_voice_file(proj: Dict[str, Any], sheet_label: str, filename: str) -> Optional[str]:
    safe_name = os.path.basename(str(filename or "").replace("\\", "/"))
    if not safe_name or not is_audio_filename(safe_name):
        return None
    folder = correction_upload_dir(proj, sheet_label)
    if not folder or not os.path.isdir(folder):
        return None
    real_root = os.path.realpath(folder)
    cand = os.path.realpath(os.path.join(folder, safe_name))
    try:
        if os.path.commonpath([real_root, cand]) != real_root:
            return None
    except ValueError:
        return None
    return cand if os.path.isfile(cand) else None


def add_comment(
    slug: str,
    sheet_label: str,
    text: str,
    author: str = "Client",
    attached_files: Optional[List[str]] = None,
    voice_notes: Optional[List[Any]] = None,
) -> Optional[Dict[str, Any]]:
    clean_text = str(text or "").strip()
    files = [str(f).strip() for f in (attached_files or []) if str(f).strip()][:20]
    voices = _normalize_voice_notes(voice_notes)
    if not clean_text and not files and not voices:
        return None
    if not clean_text:
        if voices and files:
            clean_text = f"Voice message ({len(voices)}) + {len(files)} photo(s)"
        elif voices:
            clean_text = f"🎙 Voice correction ({format_duration(voices[0].get('duration', 0))})" if len(voices) == 1 else f"🎙 {len(voices)} Voice corrections"
        else:
            clean_text = f"Attached {len(files)} replacement photo(s)"
    clean_text = clean_text[:1000]
    clean_sheet = str(sheet_label or "General").strip()[:40]
    with _LOCK:
        db = _read_db()
        proj = (db.get("projects") or {}).get(slug)
        if not isinstance(proj, dict):
            return None
        comment = {
            "id": f"c_{int(time.time() * 1000)}_{secrets.token_hex(2)}",
            "sheet_label": clean_sheet,
            "text": clean_text,
            "attachments": files,
            "voice_notes": voices,
            "author": str(author or "Client")[:40],
            "resolved": False,
            "created_at": now_iso(),
            "resolved_at": "",
        }
        comments = proj.setdefault("comments", [])
        comments.append(comment)
        if proj.get("stage") == "Final Print Ready":
            proj["stage"] = "Client Correction"
        proj["approved"] = False
        proj["updated_at"] = now_iso()
        _write_db(db)
        return dict(comment)


def find_sheet_psd_and_jpg(proj: Dict[str, Any], sheet_label: str) -> Tuple[Optional[str], Optional[str]]:
    """Locate both matching JPEG and editable PSD for a sheet label (e.g. 'Sheet 004')."""
    out_dir = str(proj.get("output_dir") or "").strip()
    if not out_dir or not os.path.isdir(out_dir):
        return None, None
    m = re.search(r"(\d+)", str(sheet_label or ""))
    num = int(m.group(1)) if m else None
    sheets = scan_output_sheets(out_dir)

    jpg_path: Optional[str] = None
    stem_match: Optional[str] = None
    if num is not None:
        for sh in sheets:
            if (str(sh.get("sheet_no")).isdigit() and int(sh["sheet_no"]) == num) or sh["index"] == num:
                jpg_path = sh["path"]
                stem_match = os.path.splitext(os.path.basename(jpg_path))[0]
                break
    if not jpg_path and sheets:
        jpg_path = sheets[0]["path"]
        stem_match = os.path.splitext(os.path.basename(jpg_path))[0]

    # Search for matching PSD in Output Dir, parent, and PSD/ subfolder
    search_dirs = [out_dir, os.path.join(out_dir, "PSD"), os.path.dirname(out_dir), os.path.join(os.path.dirname(out_dir), "PSD")]
    psd_path: Optional[str] = None
    seen = set()
    for d in search_dirs:
        if not d or not os.path.isdir(d):
            continue
        nd = os.path.normcase(os.path.abspath(d))
        if nd in seen:
            continue
        seen.add(nd)
        if stem_match:
            exact = os.path.join(d, stem_match + ".psd")
            if os.path.isfile(exact):
                psd_path = exact
                break
        if num is not None:
            for entry in os.listdir(d):
                if not entry.lower().endswith(".psd"):
                    continue
                em = re.search(r"(\d+)", os.path.splitext(entry)[0])
                if em and int(em.group(1)) == num:
                    psd_path = os.path.join(d, entry)
                    break
            if psd_path:
                break
    return psd_path, jpg_path


def correction_upload_dir(proj: Dict[str, Any], sheet_label: str) -> str:
    """Folder where replacement photos for a specific correction sheet are saved."""
    base = str(proj.get("upload_dir") or "").strip()
    if not base:
        out_dir = str(proj.get("output_dir") or "").strip()
        base = os.path.join(os.path.dirname(out_dir) if out_dir else STATE_DIR, "Client_Correction_Photos")
    safe_lbl = re.sub(r"[^A-Za-z0-9_-]+", "_", str(sheet_label or "General")).strip("_") or "General"
    return os.path.join(base, "Corrections", safe_lbl)


def set_comment_resolved(slug: str, comment_id: str, resolved: bool) -> bool:
    with _LOCK:
        db = _read_db()
        proj = (db.get("projects") or {}).get(slug)
        if not isinstance(proj, dict):
            return False
        for c in proj.get("comments") or []:
            if str(c.get("id")) == str(comment_id):
                c["resolved"] = bool(resolved)
                c["resolved_at"] = now_iso() if resolved else ""
                proj["updated_at"] = now_iso()
                _write_db(db)
                return True
        return False


def approve_project(slug: str, note: str = "") -> Optional[Dict[str, Any]]:
    with _LOCK:
        db = _read_db()
        proj = (db.get("projects") or {}).get(slug)
        if not isinstance(proj, dict):
            return None
        proj["approved"] = True
        proj["approved_at"] = now_iso()
        proj["approved_note"] = str(note or "").strip()[:500]
        if proj.get("stage") in ("Photos Received", "Designing", "Client Correction"):
            proj["stage"] = "Final Print Ready"
        proj["updated_at"] = now_iso()
        _write_db(db)
        return dict(proj)


def build_whatsapp_direct_url(phone: str, message: str) -> str:
    """Build direct https://wa.me/<digits>?text=... URL opening that exact client chat."""
    import urllib.parse
    digits = re.sub(r"\D+", "", str(phone or ""))
    # Auto-prepend India country code 91 for standard 10-digit mobile numbers
    if len(digits) == 10 and digits[0] in "6789":
        digits = "91" + digits
    enc = urllib.parse.quote(str(message or ""), safe="")
    if digits:
        return f"https://wa.me/{digits}?text={enc}"
    return f"https://wa.me/?text={enc}"


def build_whatsapp_message(project: Dict[str, Any], base_url: str, direct_url: str = "") -> str:
    clean_base = str(base_url or "").rstrip("/")
    url = str(direct_url or "").strip() or f"{clean_base}/c/{project.get('slug', '')}"
    studio = str(project.get("studio_name") or DEFAULT_STUDIO_NAME)
    title = str(project.get("event_title") or project.get("client_name") or "Your Album")
    pin = str(project.get("pin") or "----")
    sheets = scan_output_sheets(str(project.get("output_dir") or ""))
    target = int(project.get("target_sheets") or 40)
    return (
        f"*{studio}*\n"
        f"{title} - 3D Flipbook Album Preview\n\n"
        f"வணக்கம்! உங்கள் ஆல்பம் 3D Flipbook ({len(sheets)}/{target} Sheets) தயாராக உள்ளது.\n"
        f"கீழே உள்ள லிங்கை டச் செய்து பிரவுசரில் பார்க்கவும்:\n\n"
        f"{url}\n\n"
        f"PIN: {pin}"
    )
