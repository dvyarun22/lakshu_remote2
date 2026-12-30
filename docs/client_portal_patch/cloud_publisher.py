"""Permanent 24/7 Cloud 3D Flipbook Publisher (GitHub Pages via REST API).

Reuses the studio's existing GitHub Pages configuration in `ar_config.json`
so published 3D Flipbook links stay live 24/7 EVEN WHEN THE STUDIO PC IS OFF:
  https://<username>.github.io/<repo>/albums/<slug>/

Key guarantees:
  - Link NEVER changes and NEVER expires on PC restart / sleep.
  - Stays live until the studio explicitly clicks 'Close Cloud Link'.
  - Incremental sync: SHA-1 manifest skips unchanged sheets on re-publish.
  - Closing removes all hosted sheet images and replaces index.html with a
    clean 'Preview Closed by Studio' notice immediately.
  - Never logs or exposes the GitHub PAT token.
"""

from __future__ import annotations

import base64
import hashlib
import html
import json
import os
import re
import time
from typing import Any, Callable, Dict, List, Optional, Tuple

from PIL import Image, ImageOps

from . import storage, watermark

try:
    import requests  # type: ignore
    _HAS_REQUESTS = True
except Exception:
    requests = None
    _HAS_REQUESTS = False

CLOUD_MAX_DIM = 2600
CLOUD_JPEG_QUALITY = 88
CLOUD_DIR = os.path.join(storage.CACHE_DIR, "cloud_builds")
API_ROOT = "https://api.github.com"


def load_github_config() -> Dict[str, Any]:
    """Reuse existing ar_config.json via ar_frame_builder (never logs PAT)."""
    try:
        import ar_frame_builder as afb
        cfg = afb.load_config()
        if isinstance(cfg, dict):
            return cfg
    except Exception:
        pass
    # Direct fallback read
    cfg_path = os.path.join(os.path.dirname(storage.PORTAL_DIR), "ar_config.json")
    if os.path.isfile(cfg_path):
        try:
            with open(cfg_path, "r", encoding="utf-8") as fh:
                data = json.load(fh)
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    return {}


def is_cloud_configured(cfg: Optional[Dict[str, Any]] = None) -> bool:
    c = cfg if cfg is not None else load_github_config()
    return bool(
        str(c.get("github_username") or "").strip()
        and str(c.get("repo_name") or "").strip()
        and str(c.get("github_pat") or "").strip()
    )


def compute_album_live_url(slug: str, cfg: Optional[Dict[str, Any]] = None) -> str:
    c = cfg if cfg is not None else load_github_config()
    owner = str(c.get("github_username") or "").strip()
    repo = str(c.get("repo_name") or "").strip()
    clean_slug = storage.slugify(slug)
    if not owner or not repo:
        return ""
    if repo.lower() == f"{owner.lower()}.github.io":
        return f"https://{owner}.github.io/albums/{clean_slug}/"
    return f"https://{owner}.github.io/{repo}/albums/{clean_slug}/"


def _sha256_hex(text: str) -> str:
    return hashlib.sha256(str(text or "").encode("utf-8")).hexdigest()


def _file_sha1(path: str) -> str:
    h = hashlib.sha1()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def prepare_cloud_sheet_jpeg(
    src_path: str,
    dst_path: str,
    studio_name: str,
    *,
    watermark_enabled: bool = False,
    max_dim: int = CLOUD_MAX_DIM,
    quality: int = CLOUD_JPEG_QUALITY,
) -> Tuple[str, str]:
    """Render a crisp, fast-loading cloud JPEG (optionally watermarked) and return (path, sha1)."""
    os.makedirs(os.path.dirname(dst_path), exist_ok=True)
    with Image.open(src_path) as raw:
        im = ImageOps.exif_transpose(raw).convert("RGB")
        if max(im.size) > max_dim:
            im.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
        if watermark_enabled:
            im = watermark.apply_watermark_image(im, studio_name) if hasattr(watermark, "apply_watermark_image") else im
        im.save(dst_path, format="JPEG", quality=quality, optimize=True, progressive=True)
    if watermark_enabled and not hasattr(watermark, "apply_watermark_image"):
        wm_p = watermark.render_watermarked_preview(dst_path, studio_name, enabled=True)
        if wm_p and os.path.isfile(wm_p):
            with Image.open(wm_p) as wim:
                wim.convert("RGB").save(dst_path, format="JPEG", quality=quality, optimize=True, progressive=True)
    return dst_path, _file_sha1(dst_path)


def build_closed_html(event_title: str, studio_name: str) -> str:
    safe_t = html.escape(str(event_title or "Album Preview"))
    safe_s = html.escape(str(studio_name or storage.DEFAULT_STUDIO_NAME))
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{safe_t} — Preview Closed</title>
<style>
  body {{
    margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center;
    background: radial-gradient(circle at 50% 25%, #1a2033 0%, #080a0f 70%);
    color: #f3f6fb; font-family: "Segoe UI", system-ui, sans-serif; text-align: center; padding: 24px;
  }}
  .card {{
    max-width: 440px; padding: 34px 26px; border-radius: 18px;
    background: #121622; border: 1px solid #2d354b; box-shadow: 0 24px 60px rgba(0,0,0,.7);
  }}
  .studio {{ color: #f5c542; font-size: 11px; font-weight: 800; letter-spacing: 2px; text-transform: uppercase; }}
  h1 {{ margin: 12px 0 8px; font-size: 22px; }}
  p {{ color: #94a3b8; font-size: 14px; line-height: 1.55; margin: 6px 0; }}
</style>
</head>
<body>
  <div class="card">
    <div class="studio">{safe_s}</div>
    <h1>🔒 Album Preview Closed</h1>
    <p><strong>{safe_t}</strong></p>
    <p>This preview link has been closed by the studio.<br>இந்த ஆல்பம் பிரிவியூ லிங்க் ஸ்டுடியோவால் மூடப்பட்டுள்ளது.</p>
    <p style="font-size:12px;margin-top:16px;color:#64748b;">Please contact {safe_s} if you need access again.</p>
  </div>
</body>
</html>
"""


def build_cloud_flipbook_html(
    proj: Dict[str, Any],
    sheets_meta: List[Dict[str, Any]],
    *,
    studio_whatsapp: str = "",
    cover_meta: Optional[Dict[str, Any]] = None,
) -> str:
    """Generate a self-contained permanent 3D Flipbook HTML with Hardbound 12x18 Pad Cover, PIN gate, 8x zoom & anti-screenshot."""
    title = str(proj.get("event_title") or proj.get("client_name") or "Wedding Album")
    studio = str(proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME)
    pin_hash = _sha256_hex(f"{proj.get('slug', '')}::{proj.get('pin', '1234')}")
    allow_shot = bool(proj.get("allow_screenshot", False))
    safe_wa = re.sub(r"\D+", "", str(studio_whatsapp or ""))
    if len(safe_wa) == 10 and safe_wa[0] in "6789":
        safe_wa = "91" + safe_wa

    project_id = str(proj.get("project_id") or proj.get("slug") or "")
    config_json = json.dumps(
        {
            "projectId": project_id,
            "slug": proj.get("slug", ""),
            "title": title,
            "studio": studio,
            "pinHash": pin_hash,
            "allowScreenshot": allow_shot,
            "studioWhatsapp": safe_wa,
            "cover": cover_meta or {"has_cover": False},
            "sheets": sheets_meta,
        },
        ensure_ascii=False,
    )
    safe_title = html.escape(title)
    safe_studio = html.escape(studio)

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes">
<title>{safe_title} — 3D Album Flipbook</title>
<style>
  :root {{
    --bg: #080a0f; --panel: #121622; --card: #191f2f;
    --gold: #f5c542; --gold-soft: rgba(245,197,66,.16);
    --text: #f3f6fb; --muted: #94a3b8; --border: #263047; --ok: #22c55e;
  }}
  * {{ box-sizing: border-box; -webkit-tap-highlight-color: transparent; }}
  html, body {{
    margin: 0; padding: 0; min-height: 100dvh; overflow-x: hidden;
    background: radial-gradient(circle at 50% 20%, #1a2033 0%, var(--bg) 65%);
    color: var(--text); font-family: "Segoe UI", system-ui, -apple-system, sans-serif;
    -webkit-user-select: none; user-select: none; -webkit-touch-callout: none;
  }}
  input, textarea, select {{ -webkit-user-select: text; user-select: text; }}
  canvas {{ display: block; pointer-events: none; -webkit-user-drag: none; }}
  .hidden {{ display: none !important; }}

  /* PIN Gate */
  .pin-wrap {{
    position: fixed; inset: 0; z-index: 500;
    background: radial-gradient(circle at 50% 25%, #1f263c 0%, #07090e 72%);
    display: flex; align-items: center; justify-content: center; padding: 20px;
  }}
  .pin-card {{
    width: 100%; max-width: 390px; background: var(--panel);
    border: 1px solid var(--border); border-top: 3px solid var(--gold);
    border-radius: 18px; padding: 28px 22px; text-align: center;
    box-shadow: 0 24px 65px rgba(0,0,0,.78);
  }}
  .pin-inp {{
    width: 170px; margin: 16px auto 12px; display: block; padding: 12px;
    border-radius: 12px; border: 1px solid #394666; background: #0c0f16;
    color: var(--gold); font-size: 24px; font-weight: 800; letter-spacing: 8px;
    text-align: center; outline: none;
  }}
  .pin-inp:focus {{ border-color: var(--gold); }}
  .pin-err {{ color: #f87171; font-size: 12px; min-height: 18px; margin-top: 6px; }}

  header {{
    display: flex; align-items: center; justify-content: space-between; gap: 10px;
    padding: 10px 16px; background: rgba(10,13,20,.92); border-bottom: 1px solid var(--border);
    position: sticky; top: 0; z-index: 50; backdrop-filter: blur(10px);
  }}
  .brand-studio {{ font-size: 9px; font-weight: 800; letter-spacing: 1.8px; color: var(--gold); text-transform: uppercase; }}
  .brand-title {{ font-size: 16px; font-weight: 800; line-height: 1.15; }}
  .hdr-right {{ display: flex; gap: 6px; align-items: center; flex-shrink: 0; }}
  .btn {{
    border: 0; border-radius: 10px; padding: 8px 13px; font-size: 12px; font-weight: 800;
    cursor: pointer; background: var(--card); color: var(--text); transition: transform .1s, filter .15s;
  }}
  .btn:hover {{ filter: brightness(1.12); }}
  .btn:active {{ transform: scale(.96); }}
  .btn:disabled {{ opacity: .38; cursor: not-allowed; }}
  .btn-gold {{ background: linear-gradient(135deg, #f5c542 0%, #c9971a 100%); color: #111319; }}
  .btn-green {{ background: linear-gradient(135deg, #22c55e 0%, #15803d 100%); color: #fff; }}
  .btn-ghost {{ background: transparent; border: 1px solid var(--border); color: var(--muted); padding: 6px 10px; font-size: 11px; }}
  .tag {{ padding: 3px 9px; border-radius: 999px; background: var(--gold-soft); color: var(--gold); font-size: 11px; font-weight: 800; }}

  .hero {{ max-width: 1240px; margin: 0 auto; padding: 14px 12px 24px; display: flex; flex-direction: column; align-items: center; }}
  .book-arena {{
    width: 100%; max-width: 1120px; min-height: clamp(240px, 56vw, 450px);
    display: flex; align-items: center; justify-content: center;
    perspective: 2400px; position: relative; padding: 14px 8px 18px; touch-action: pan-y;
  }}
  .album-cover {{
    width: min(88vw, 460px); aspect-ratio: 3 / 2.2;
    border-radius: 6px 14px 14px 6px;
    background: linear-gradient(145deg, #211d17 0%, #101219 52%, #1d1a14 100%);
    border: 2px solid #8a6d29;
    box-shadow: -10px 0 0 #090b10, -13px 0 18px rgba(0,0,0,.6), 0 28px 65px rgba(0,0,0,.8), inset 10px 0 22px rgba(0,0,0,.65);
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    text-align: center; padding: 28px 24px; position: relative; cursor: pointer;
    transform-style: preserve-3d; transition: transform .6s cubic-bezier(.22,.61,.36,1);
  }}
  .album-cover::before {{
    content: ""; position: absolute; inset: 12px; border: 1px solid rgba(245,197,66,.35); border-radius: 4px 10px 10px 4px; pointer-events: none;
  }}
  .cover-tag {{ font-size: 10px; font-weight: 800; letter-spacing: 2.6px; color: var(--gold); text-transform: uppercase; margin-bottom: 10px; }}
  .cover-title {{ font-size: clamp(20px, 4vw, 29px); font-weight: 800; color: #fff8e6; line-height: 1.2; margin: 0 0 8px; }}
  .cover-sub {{ font-size: 12px; color: #cbb67c; margin-bottom: 20px; }}
  .cover-open-btn {{
    padding: 11px 22px; border-radius: 999px; border: 0; font-size: 13px; font-weight: 800;
    background: linear-gradient(135deg, #f5c542 0%, #c9971a 100%); color: #121212;
    cursor: pointer; box-shadow: 0 8px 24px rgba(245,197,66,.3); z-index: 2;
  }}
  .pad-stage {{ display: flex; flex-direction: column; align-items: center; gap: 16px; width: 100%; padding: 8px 12px 6px; }}
  .album-pad {{
    position: relative; display: inline-block; max-width: min(88vw, 600px);
    background: linear-gradient(145deg, #2b241b 0%, #171411 55%, #231d15 100%);
    border-radius: 5px 10px 10px 5px; border: 1px solid #6b5626; cursor: pointer;
    transform-style: preserve-3d; transition: transform .55s cubic-bezier(.22,.61,.36,1);
  }}
  .album-pad.front {{
    padding: 8px 7px 8px 22px;
    box-shadow: 3px 3px 0 -1px #ebe3d0, 5px 5px 0 -1px #bfb49a, 8px 8px 0 -1px #ece4d2, 10px 10px 0 -1px #a89d84, 13px 13px 0 -1px #e2d9c3, 16px 26px 46px rgba(0,0,0,.85);
  }}
  .album-pad.back {{
    padding: 8px 22px 8px 7px; border-radius: 10px 5px 5px 10px;
    box-shadow: -3px 3px 0 -1px #ebe3d0, -5px 5px 0 -1px #bfb49a, -8px 8px 0 -1px #ece4d2, -10px 10px 0 -1px #a89d84, -13px 13px 0 -1px #e2d9c3, -16px 26px 46px rgba(0,0,0,.85);
  }}
  .album-pad.front:hover {{ transform: perspective(1600px) rotateY(-6deg) translateY(-3px); }}
  .album-pad.back:hover  {{ transform: perspective(1600px) rotateY(6deg) translateY(-3px); }}
  .pad-face {{ position: relative; overflow: hidden; border-radius: 3px; box-shadow: inset 0 0 0 1px rgba(245,197,66,.32); background: #101219; }}
  .pad-face canvas {{ display: block; width: auto; height: auto; max-width: min(82vw, 560px); max-height: clamp(240px, 50vw, 405px); }}
  .pad-spine {{ position: absolute; top: 0; bottom: 0; width: 22px; pointer-events: none; z-index: 4; }}
  .album-pad.front .pad-spine {{ left: 0; border-radius: 5px 0 0 5px; background: linear-gradient(90deg, rgba(0,0,0,.7) 0%, rgba(255,220,145,.16) 42%, rgba(0,0,0,.72) 72%, rgba(255,255,255,.12) 86%, rgba(0,0,0,.22) 100%); border-right: 1px solid rgba(245,197,66,.28); }}
  .album-pad.back .pad-spine {{ right: 0; border-radius: 0 5px 5px 0; background: linear-gradient(270deg, rgba(0,0,0,.7) 0%, rgba(255,220,145,.16) 42%, rgba(0,0,0,.72) 72%, rgba(255,255,255,.12) 86%, rgba(0,0,0,.22) 100%); border-left: 1px solid rgba(245,197,66,.28); }}
  .pad-sheen {{ position: absolute; inset: 0; pointer-events: none; z-index: 3; background: linear-gradient(125deg, rgba(255,255,255,.12) 0%, rgba(255,255,255,0) 34%, rgba(0,0,0,.1) 100%); }}
  .pad-caption {{ font-size: 11px; color: #cbb67c; font-weight: 700; letter-spacing: .6px; text-align: center; }}

  .book-open {{
    width: 100%; max-width: 1080px; position: relative; display: flex; align-items: stretch; justify-content: center;
    border-radius: 8px; box-shadow: 0 30px 70px rgba(0,0,0,.85), 0 0 0 4px #1f1b15, 0 0 0 5px #5e4b20;
    background: #0c0f16; transform-style: preserve-3d;
  }}
  .half-page {{ position: relative; width: 50%; overflow: hidden; background: #0c0f16; }}
  .half-page.left {{ border-radius: 6px 0 0 6px; }}
  .half-page.right {{ border-radius: 0 6px 6px 0; }}
  .half-page canvas {{ width: 100%; height: auto; display: block; }}
  .spine-shadow {{
    position: absolute; top: 0; bottom: 0; left: 50%; width: 38px; transform: translateX(-50%);
    background: linear-gradient(90deg, rgba(0,0,0,0) 0%, rgba(0,0,0,.52) 47%, rgba(255,255,255,.12) 50%, rgba(0,0,0,.52) 53%, rgba(0,0,0,0) 100%);
    pointer-events: none; z-index: 12;
  }}
  .click-zone {{ position: absolute; top: 0; bottom: 0; width: 36%; z-index: 15; cursor: pointer; }}
  .click-zone.prev {{ left: 0; }}
  .click-zone.next {{ right: 0; }}

  .turn-leaf {{ position: absolute; top: 0; bottom: 0; width: 50%; z-index: 20; transform-style: preserve-3d; pointer-events: none; will-change: transform; }}
  .turn-leaf.from-right {{ left: 50%; transform-origin: left center; animation: turnForward var(--flip-dur, 2.2s) cubic-bezier(.42,.06,.24,1) forwards; }}
  .turn-leaf.from-left {{ left: 0; transform-origin: right center; animation: turnBackward var(--flip-dur, 2.2s) cubic-bezier(.42,.06,.24,1) forwards; }}
  .leaf-face {{ position: absolute; inset: 0; backface-visibility: hidden; -webkit-backface-visibility: hidden; background: #10141d; overflow: hidden; }}
  .leaf-face canvas {{ width: 100%; height: 100%; object-fit: cover; }}
  .leaf-face.back {{ transform: rotateY(180deg); }}
  .leaf-sheen {{ position: absolute; inset: 0; pointer-events: none; background: linear-gradient(90deg, rgba(0,0,0,.35) 0%, rgba(255,255,255,.12) 50%, rgba(0,0,0,.22) 100%); }}
  .turn-cast-shadow {{ position: absolute; inset: 0; z-index: 18; pointer-events: none; animation: castSweep var(--flip-dur, 2.2s) cubic-bezier(.42,.06,.24,1) forwards; }}
  @keyframes castSweep {{ 0% {{ background: rgba(0,0,0,0); }} 48% {{ background: linear-gradient(90deg, rgba(0,0,0,0) 20%, rgba(0,0,0,.34) 50%, rgba(0,0,0,0) 80%); }} 100% {{ background: rgba(0,0,0,0); }} }}
  @keyframes turnForward {{ 0% {{ transform: rotateY(0deg); }} 100% {{ transform: rotateY(-180deg); }} }}
  @keyframes turnBackward {{ 0% {{ transform: rotateY(0deg); }} 100% {{ transform: rotateY(180deg); }} }}

  .book-loader {{ position: absolute; inset: 0; z-index: 25; display: flex; align-items: center; justify-content: center; background: rgba(8,10,15,.55); color: var(--gold); font-size: 13px; font-weight: 700; }}
  .controls {{
    width: 100%; max-width: 1080px; margin-top: 8px;
    display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap;
    background: rgba(18,22,34,.92); border: 1px solid var(--border); border-radius: 14px; padding: 9px 12px;
  }}
  .ctrl-group {{ display: flex; align-items: center; gap: 6px; }}
  .page-pill {{ padding: 6px 12px; border-radius: 9px; background: #0c0f16; border: 1px solid var(--border); color: var(--gold); font-size: 12px; font-weight: 800; min-width: 96px; text-align: center; }}
  select.sheet-sel {{ background: #0c0f16; color: var(--text); border: 1px solid var(--border); border-radius: 9px; padding: 6px 8px; font-size: 12px; font-weight: 700; }}
  .slider-wrap {{ flex: 1; min-width: 120px; display: flex; align-items: center; }}
  .slider-wrap input[type="range"] {{ width: 100%; accent-color: var(--gold); }}

  .simple-actions {{ width: 100%; max-width: 1080px; margin-top: 12px; display: grid; grid-template-columns: 1.5fr 1fr; gap: 12px; }}
  .card {{ background: var(--panel); border: 1px solid var(--border); border-radius: 14px; padding: 14px; }}
  .card-title {{ font-size: 13px; font-weight: 800; color: var(--gold); margin: 0 0 8px; display: flex; justify-content: space-between; align-items: center; gap: 8px; }}
  textarea {{
    width: 100%; min-height: 62px; resize: vertical; background: #0c0f16; color: var(--text);
    border: 1px solid var(--border); border-radius: 10px; padding: 9px 11px; font-size: 13px; font-family: inherit; outline: none;
  }}
  textarea:focus {{ border-color: var(--gold); }}
  .voice-bar {{
    display: flex; align-items: center; gap: 7px; flex-wrap: wrap;
    margin-top: 8px; padding: 8px 10px; border-radius: 10px;
    background: #0c0f16; border: 1px solid var(--border);
  }}
  .btn-voice {{
    background: linear-gradient(135deg, #0284c7 0%, #0369a1 100%); color: #fff;
    padding: 7px 12px; font-size: 12px; display: inline-flex; align-items: center; gap: 6px;
  }}
  .btn-voice.recording {{
    background: linear-gradient(135deg, #ef4444 0%, #b91c1c 100%);
    animation: recPulse 1.1s ease-in-out infinite;
  }}
  @keyframes recPulse {{
    0%, 100% {{ box-shadow: 0 0 0 0 rgba(239,68,68,.55); }}
    50% {{ box-shadow: 0 0 0 7px rgba(239,68,68,0); }}
  }}
  .voice-timer {{ font-size: 12px; font-weight: 800; color: #fca5a5; font-variant-numeric: tabular-nums; }}
  .voice-preview {{
    display: flex; align-items: center; gap: 8px; flex-wrap: wrap; width: 100%;
    margin-top: 6px; padding-top: 6px; border-top: 1px solid var(--border);
  }}
  .voice-preview audio {{ height: 32px; max-width: 100%; flex: 1; min-width: 160px; }}
  .approve-card {{
    display: flex; flex-direction: column; justify-content: space-between;
    background: linear-gradient(155deg, rgba(22,163,74,.14), rgba(18,22,34,.96));
    border-color: rgba(34,197,94,.42);
  }}

  .fs-modal {{ display: none; position: fixed; inset: 0; z-index: 100; background: rgba(5,7,10,.98); flex-direction: column; }}
  .fs-modal.open {{ display: flex; }}
  .fs-bar {{ display: flex; justify-content: space-between; align-items: center; padding: 10px 14px; background: #121622; border-bottom: 1px solid var(--border); gap: 8px; flex-wrap: wrap; }}
  .fs-view {{ flex: 1; display: flex; align-items: center; justify-content: center; overflow: hidden; touch-action: none; cursor: grab; }}
  .fs-layer {{ transform-origin: center center; }}
  .fs-layer canvas {{ max-width: 96vw; max-height: 85vh; width: auto !important; height: auto !important; }}

  body.privacy-blur .book-open, body.privacy-blur .album-cover, body.privacy-blur .fs-layer {{ filter: blur(36px) brightness(.12) !important; }}
  .anti-shot-curtain {{
    display: none; position: fixed; inset: 0; z-index: 9999; background: #05070b; color: var(--gold);
    flex-direction: column; align-items: center; justify-content: center; text-align: center; padding: 24px;
    font-size: 18px; font-weight: 800;
  }}
  body.privacy-blur .anti-shot-curtain {{ display: flex; }}
  @media (max-width: 780px) {{ .simple-actions {{ grid-template-columns: 1fr; }} }}
  @media print {{ body * {{ display: none !important; }} }}
</style>
</head>
<body>
  <!-- PIN Gate -->
  <div class="pin-wrap" id="pinGate">
    <div class="pin-card">
      <div class="brand-studio">{safe_studio}</div>
      <h2 style="margin:8px 0 6px;font-size:21px;">{safe_title}</h2>
      <p style="margin:0;color:var(--muted);font-size:13px;">Enter your 4-digit PIN to open your 3D Flipbook.<br>உங்கள் 4-இலக்க PIN எண்ணை உள்ளிடவும்.</p>
      <form id="pinForm">
        <input id="pinInput" class="pin-inp" type="password" inputmode="numeric" maxlength="6" placeholder="••••" autocomplete="off" autofocus>
        <button type="submit" class="btn btn-gold" style="width:100%;padding:12px;font-size:14px;">Unlock 3D Flipbook</button>
      </form>
      <div class="pin-err" id="pinErr"></div>
    </div>
  </div>

  <!-- Main App -->
  <div id="mainApp" class="hidden">
    <header>
      <div>
        <div class="brand-studio">{safe_studio}</div>
        <div class="brand-title">{safe_title}</div>
      </div>
      <div class="hdr-right">
        <span class="tag" id="sheetCountPill">Cover</span>
        <button type="button" class="btn btn-ghost" id="fullscreenBtn">⛶ Zoom</button>
        <button type="button" class="btn btn-ghost" id="lockBtn">Lock</button>
      </div>
    </header>

    <main class="hero">
      <div class="book-arena" id="bookArena">
        <div class="album-cover" id="coverCard">
          <div class="cover-tag">{safe_studio}</div>
          <h1 class="cover-title" id="coverTitle">{safe_title}</h1>
          <div class="cover-sub" id="coverSub"></div>
          <button type="button" class="cover-open-btn" id="coverActionBtn">Open Album ▶</button>
        </div>

        <div class="pad-stage hidden" id="padStage">
          <div class="album-pad front" id="albumPad">
            <div class="pad-spine"></div>
            <div class="pad-face">
              <canvas id="padCanvas"></canvas>
              <div class="pad-sheen"></div>
            </div>
          </div>
          <div class="pad-caption" id="padCaption"></div>
          <button type="button" class="cover-open-btn" id="padActionBtn">Open Album ▶</button>
        </div>

        <div class="book-open hidden" id="bookOpen">
          <div class="half-page left"><canvas id="leftCanvas"></canvas></div>
          <div class="half-page right"><canvas id="rightCanvas"></canvas></div>
          <div class="spine-shadow"></div>
          <div class="click-zone prev" id="zonePrev"></div>
          <div class="click-zone next" id="zoneNext"></div>
          <div id="turnHost"></div>
          <div class="book-loader hidden" id="bookLoader">Loading sheet...</div>
        </div>
      </div>

      <div class="controls">
        <div class="ctrl-group">
          <button type="button" class="btn" id="prevBtn">◀ Prev</button>
          <span class="page-pill" id="pagePill">COVER</span>
          <button type="button" class="btn btn-gold" id="nextBtn">Next ▶</button>
        </div>
        <div class="slider-wrap"><input type="range" id="pageSlider" min="0" max="1" value="0"></div>
        <div class="ctrl-group">
          <select id="flipSpeedSel" class="sheet-sel">
            <option value="2200" selected>Smooth Slow (2.2s)</option>
            <option value="3800">Extra Slow (3.8s)</option>
            <option value="1100">Normal (1.1s)</option>
          </select>
          <select id="pageSelect" class="sheet-sel"></select>
          <button type="button" class="btn btn-gold" id="ctrlZoomBtn">🔍 Full Zoom</button>
        </div>
      </div>

      <div class="simple-actions">
        <div class="card">
          <div class="card-title">
            <span>1. Send Correction (திருத்தம்)</span>
            <span class="tag" id="cmtSheetTag">Cover</span>
          </div>
          <textarea id="commentInput" maxlength="1000" placeholder="Type correction OR record a voice message below / டெக்ஸ்ட் அல்லது வாய்ஸ் மெசேஜ் அனுப்பலாம்..."></textarea>
          <div class="voice-bar">
            <button type="button" class="btn btn-voice" id="voiceRecBtn">🎙 Record Voice</button>
            <span class="voice-timer hidden" id="voiceTimer">● 0:00</span>
            <button type="button" class="btn btn-ghost" id="voiceFileBtn" title="Attach audio file">📁 Audio</button>
            <input type="file" id="voiceFileInput" accept="audio/*" class="hidden">
            <span id="voiceHint" style="font-size:11px;color:var(--muted);">வாய்ஸில் சொல்லலாம்</span>
            <div class="voice-preview hidden" id="voicePreviewBox">
              <audio id="voicePreviewAudio" controls preload="metadata"></audio>
              <span class="tag" id="voiceDurTag">0:00</span>
              <button type="button" class="btn btn-ghost" id="voiceDlBtn" title="Download voice file">⬇ Save</button>
              <button type="button" class="btn btn-ghost" id="voiceClearBtn" title="Remove">✕</button>
            </div>
          </div>
          <div style="display:flex;justify-content:space-between;align-items:center;margin-top:8px;gap:8px;flex-wrap:wrap;">
            <span id="waHintLbl" style="font-size:11px;color:var(--muted);">Send text or voice correction directly to studio on WhatsApp!</span>
            <button type="button" class="btn btn-green" id="sendWaCmtBtn">💬 Send via WhatsApp</button>
          </div>
        </div>
        <div class="card approve-card">
          <div>
            <div class="card-title" style="color:#86efac;"><span>2. OK / Complete Album</span></div>
            <p style="margin:0 0 12px;font-size:13px;color:var(--muted);line-height:1.45;">
              Everything looks great? Send print approval directly to the studio.<br>எல்லா ஷீட்டும் ஓகேவா? அச்சிட உறுதி செய்யவும்.
            </p>
          </div>
          <button type="button" class="btn btn-green" id="approveWaBtn" style="padding:12px;font-size:14px;">✔ OK / Complete for Print</button>
        </div>
      </div>
    </main>
  </div>

  <!-- Fullscreen Zoom Modal -->
  <div class="fs-modal" id="fsModal">
    <div class="fs-bar">
      <div class="ctrl-group">
        <button type="button" class="btn" id="fsPrevBtn">◀</button>
        <span class="tag" id="fsTitle">Sheet 01</span>
        <button type="button" class="btn" id="fsNextBtn">▶</button>
      </div>
      <div class="ctrl-group">
        <button type="button" class="btn" id="zoomOutBtn">−</button>
        <span class="tag" id="zoomPct">100%</span>
        <button type="button" class="btn" id="zoomInBtn">+</button>
        <button type="button" class="btn btn-ghost" id="zoom2xBtn">2×</button>
        <button type="button" class="btn btn-ghost" id="zoom4xBtn">4×</button>
        <button type="button" class="btn btn-ghost" id="zoom8xBtn">8×</button>
        <button type="button" class="btn" id="zoomResetBtn">Fit</button>
        <button type="button" class="btn btn-gold" id="fsCloseBtn">Close ✕</button>
      </div>
    </div>
    <div class="fs-view" id="fsViewport">
      <div class="fs-layer" id="fsZoomLayer"><canvas id="fsCanvas"></canvas></div>
    </div>
  </div>

  <div class="anti-shot-curtain">
    <div style="font-size:38px;margin-bottom:10px;">🔒</div>
    <div>Protected Preview — Screenshots Disabled</div>
    <div style="font-size:12px;color:#94a3b8;margin-top:8px;font-weight:600;">ஸ்கிரீன்ஷாட் எடுக்க அனுமதி இல்லை</div>
  </div>

<script>
const CFG = {config_json};
const SESSION_KEY = "thaanvi_cloud_ok_" + CFG.slug;
const SHEETS = CFG.sheets || [];
let pos = 0, flipping = false;
const imgCache = new Map();

let micGuardActive = false;
function shotsAllowed() {{ return !!CFG.allowScreenshot; }}
function triggerShield(ms = 1800) {{
  if (shotsAllowed() || micGuardActive) return;
  document.body.classList.add("privacy-blur");
  clearTimeout(triggerShield._t);
  if (ms > 0) triggerShield._t = setTimeout(() => document.body.classList.remove("privacy-blur"), ms);
}}
function clearShield() {{ clearTimeout(triggerShield._t); document.body.classList.remove("privacy-blur"); }}
document.addEventListener("contextmenu", (e) => {{ if (!shotsAllowed()) e.preventDefault(); }});
document.addEventListener("dragstart", (e) => {{ if (!shotsAllowed()) e.preventDefault(); }});
document.addEventListener("keydown", (e) => {{
  const k = (e.key || "").toLowerCase();
  if (!shotsAllowed()) {{
    if ((e.ctrlKey || e.metaKey) && ["s","p","u"].includes(k)) e.preventDefault();
    if ((e.ctrlKey || e.metaKey) && e.shiftKey && ["s","i","j","3","4","5"].includes(k)) {{ e.preventDefault(); triggerShield(2400); }}
    if (e.key === "PrintScreen" || e.key === "F12") {{ e.preventDefault(); triggerShield(2600); try {{ navigator.clipboard.writeText(""); }} catch(_){{}} }}
  }}
  if (!document.getElementById("mainApp").classList.contains("hidden")) {{
    if (e.key === "ArrowRight") goTo(pos + 1);
    if (e.key === "ArrowLeft") goTo(pos - 1);
    if (e.key === "Escape") closeFS();
  }}
}});
window.addEventListener("blur", () => {{ if (!shotsAllowed()) triggerShield(0); }});
window.addEventListener("focus", clearShield);
document.addEventListener("visibilitychange", () => {{ if (document.hidden && !shotsAllowed()) triggerShield(0); else clearShield(); }});

async function sha256Hex(str) {{
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(str));
  return Array.from(new Uint8Array(buf)).map(b => b.toString(16).padStart(2, "0")).join("");
}}
let __thaanviStopped = false;
async function __thaanviCheckProjectActive() {{
  try {{
    const r = await fetch("../projects.json?t=" + Date.now(), {{ cache: "no-store" }});
    if (!r.ok) return true;
    const reg = await r.json();
    const entry = reg && reg.projects && reg.projects[CFG.slug];
    if (entry && entry.active === false) {{
      __thaanviStopped = true;
      const msg = entry.closed_message || "This album preview has been stopped by the studio.";
      const pg = document.getElementById("pinGate");
      if (pg) {{
        pg.classList.remove("hidden");
        pg.innerHTML = `<div class="pin-card" style="max-width:440px;">
          <div class="brand-studio">${{CFG.studio || "Studio"}}</div>
          <h2 style="margin:12px 0 8px;">🔒 Preview Link Stopped</h2>
          <p style="color:#f5c542;font-weight:700;margin:0 0 8px;">லிங்க் நிறுத்தப்பட்டுள்ளது</p>
          <p style="color:#94a3b8;font-size:13px;line-height:1.5;">${{msg}}</p>
        </div>`;
      }}
      const ma = document.getElementById("mainApp");
      if (ma) ma.classList.add("hidden");
      return false;
    }}
  }} catch (_) {{}}
  return true;
}}
__thaanviCheckProjectActive();

function unlockUI() {{
  if (__thaanviStopped) return;
  document.getElementById("pinGate").classList.add("hidden");
  document.getElementById("mainApp").classList.remove("hidden");
  paintPos(0);
}}
document.getElementById("pinForm").addEventListener("submit", async (e) => {{
  e.preventDefault();
  if (!(await __thaanviCheckProjectActive())) return;
  const val = document.getElementById("pinInput").value.trim();
  const h = await sha256Hex(CFG.slug + "::" + val);
  if (h === CFG.pinHash) {{
    try {{ sessionStorage.setItem(SESSION_KEY, h); }} catch (_) {{}}
    unlockUI();
  }} else {{
    document.getElementById("pinErr").textContent = "Incorrect PIN. Try again.";
  }}
}});
document.getElementById("lockBtn").addEventListener("click", () => {{
  try {{ sessionStorage.removeItem(SESSION_KEY); }} catch (_) {{}}
  location.reload();
}});

function pad2(n) {{ return String(n).padStart(2, "0"); }}
function posLabel(p) {{
  if (p <= 0) return "COVER";
  if (p > SHEETS.length) return "BACK COVER";
  return SHEETS[p - 1].label;
}}
async function fetchCanvas(sh) {{
  if (imgCache.has(sh.file)) return imgCache.get(sh.file);
  const url = `./sheets/${{sh.file}}?v=${{encodeURIComponent(sh.hash || "")}}`;
  const cv = await new Promise((resolve, reject) => {{
    const img = new Image();
    img.crossOrigin = "anonymous";
    img.onload = () => {{
      const c = document.createElement("canvas");
      c.width = img.naturalWidth; c.height = img.naturalHeight;
      c.getContext("2d").drawImage(img, 0, 0);
      resolve(c);
    }};
    img.onerror = () => reject(new Error("Load error"));
    img.src = url;
  }});
  if (imgCache.size >= 10) imgCache.delete(imgCache.keys().next().value);
  imgCache.set(sh.file, cv);
  return cv;
}}
function drawHalf(src, dst, side) {{
  const hw = Math.floor(src.width / 2);
  const sx = side === "left" ? 0 : hw;
  const sw = side === "left" ? hw : src.width - hw;
  dst.width = sw; dst.height = src.height;
  dst.getContext("2d").drawImage(src, sx, 0, sw, src.height, 0, 0, sw, src.height);
}}
function halfCopy(src, side) {{ const c = document.createElement("canvas"); drawHalf(src, c, side); return c; }}

function renderControls() {{
  const n = SHEETS.length, maxP = n + 1;
  const slider = document.getElementById("pageSlider"), sel = document.getElementById("pageSelect");
  slider.min = "0"; slider.max = String(maxP); slider.value = String(pos);
  if (!sel.options.length) {{
    const o0 = new Option("Front Cover", "0"); sel.add(o0);
    SHEETS.forEach((s, i) => sel.add(new Option(s.label, String(i + 1))));
    sel.add(new Option("Back Cover", String(maxP)));
  }}
  sel.value = String(pos);
  const lbl = posLabel(pos);
  document.getElementById("pagePill").textContent = lbl;
  document.getElementById("sheetCountPill").textContent = pos > 0 && pos <= n ? `${{pad2(pos)}} / ${{pad2(n)}}` : lbl;
  document.getElementById("cmtSheetTag").textContent = lbl;
  document.getElementById("fsTitle").textContent = lbl;
  document.getElementById("prevBtn").disabled = pos <= 0;
  document.getElementById("nextBtn").disabled = pos >= maxP;
}}

async function paintPos(p, fromPos = null) {{
  const n = SHEETS.length, maxP = n + 1;
  const cover = document.getElementById("coverCard"), padStage = document.getElementById("padStage"), albumPad = document.getElementById("albumPad");
  const open = document.getElementById("bookOpen"), loader = document.getElementById("bookLoader"), turnHost = document.getElementById("turnHost");
  turnHost.innerHTML = "";
  if (p === 0 || p === maxP) {{
    open.classList.add("hidden");
    const back = p === maxP;
    if (CFG.cover && CFG.cover.has_cover) {{
      cover.classList.add("hidden"); padStage.classList.remove("hidden");
      albumPad.className = "album-pad " + (back ? "back" : "front");
      document.getElementById("padCaption").textContent = back ? `BACK COVER • ${{CFG.title}} • End of ${{n}} Sheet(s)` : `${{CFG.studio}} • ${{n}} Sheet(s) • Tap Pad to Open`;
      const pbtn = document.getElementById("padActionBtn");
      pbtn.textContent = back ? "◀ Back to Start" : "Open Album ▶";
      pbtn.onclick = () => goTo(back ? 0 : 1);
      albumPad.onclick = () => goTo(back ? 0 : 1);
      try {{
        const csh = {{ file: back ? CFG.cover.back : CFG.cover.front, hash: back ? CFG.cover.back_hash : CFG.cover.front_hash }};
        const cv = await fetchCanvas(csh);
        const pc = document.getElementById("padCanvas");
        pc.width = cv.width; pc.height = cv.height;
        pc.getContext("2d").drawImage(cv, 0, 0);
      }} catch (_) {{ padStage.classList.add("hidden"); cover.classList.remove("hidden"); }}
      renderControls();
      return;
    }}
    padStage.classList.add("hidden"); cover.classList.remove("hidden");
    document.getElementById("coverTitle").textContent = back ? "Thank You!" : CFG.title;
    document.getElementById("coverSub").textContent = back ? `${{CFG.title}} • End of ${{n}} Sheet(s)` : `${{n}} Album Sheet(s) • Swipe or click Open`;
    const btn = document.getElementById("coverActionBtn");
    btn.textContent = back ? "◀ Back to Start" : "Open Album ▶";
    btn.onclick = () => goTo(back ? 0 : 1);
    renderControls();
    return;
  }}
  padStage.classList.add("hidden"); cover.classList.add("hidden"); open.classList.remove("hidden"); renderControls();
  const sh = SHEETS[p - 1];
  const prevSh = fromPos && fromPos >= 1 && fromPos <= n ? SHEETS[fromPos - 1] : null;
  const dir = fromPos !== null && p > fromPos ? "next" : (fromPos !== null && p < fromPos ? "prev" : "");
  loader.classList.remove("hidden");
  try {{
    const cv = await fetchCanvas(sh);
    const lc = document.getElementById("leftCanvas"), rc = document.getElementById("rightCanvas");
    if (prevSh && dir && !flipping) {{
      flipping = true;
      const oldCv = await fetchCanvas(prevSh);
      const durMs = Number(document.getElementById("flipSpeedSel").value || 2200);
      turnHost.style.setProperty("--flip-dur", `${{(durMs / 1000).toFixed(2)}}s`);
      const cast = document.createElement("div"); cast.className = "turn-cast-shadow";
      const leaf = document.createElement("div"); leaf.className = "turn-leaf " + (dir === "next" ? "from-right" : "from-left");
      const front = document.createElement("div"); front.className = "leaf-face front";
      const back = document.createElement("div"); back.className = "leaf-face back";
      if (dir === "next") {{
        drawHalf(oldCv, lc, "left"); drawHalf(cv, rc, "right");
        front.appendChild(halfCopy(oldCv, "right")); back.appendChild(halfCopy(cv, "left"));
      }} else {{
        drawHalf(cv, lc, "left"); drawHalf(oldCv, rc, "right");
        front.appendChild(halfCopy(oldCv, "left")); back.appendChild(halfCopy(cv, "right"));
      }}
      front.appendChild(Object.assign(document.createElement("div"), {{ className: "leaf-sheen" }}));
      back.appendChild(Object.assign(document.createElement("div"), {{ className: "leaf-sheen" }}));
      leaf.append(front, back); turnHost.append(cast, leaf); loader.classList.add("hidden");
      setTimeout(() => {{ drawHalf(cv, lc, "left"); drawHalf(cv, rc, "right"); turnHost.innerHTML = ""; flipping = false; }}, durMs + 30);
    }} else {{
      drawHalf(cv, lc, "left"); drawHalf(cv, rc, "right"); loader.classList.add("hidden");
    }}
    if (document.getElementById("fsModal").classList.contains("open")) {{
      const fsc = document.getElementById("fsCanvas"); fsc.width = cv.width; fsc.height = cv.height;
      fsc.getContext("2d").drawImage(cv, 0, 0);
    }}
    if (p < n) fetchCanvas(SHEETS[p]).catch(() => {{}});
    if (p > 1) fetchCanvas(SHEETS[p - 2]).catch(() => {{}});
  }} catch (_) {{ loader.classList.add("hidden"); }}
}}

let inZoom = 1, inPX = 0, inPY = 0, inPinch = 0, inDrag = false, inDX = 0, inDY = 0;
const bookEl = document.getElementById("bookOpen");
function applyInZoom() {{
  inZoom = Math.max(1, Math.min(8, inZoom));
  if (inZoom <= 1.02) {{ inZoom = 1; inPX = 0; inPY = 0; }}
  bookEl.style.transform = inZoom > 1 ? `translate(${{inPX}}px, ${{inPY}}px) scale(${{inZoom}})` : "";
  bookEl.style.zIndex = inZoom > 1 ? "30" : "";
}}
function goTo(np) {{
  const cl = Math.max(0, Math.min(SHEETS.length + 1, Number(np)));
  if (cl === pos || flipping) return;
  inZoom = 1; inPX = 0; inPY = 0; applyInZoom();
  const old = pos; pos = cl; paintPos(cl, old);
}}
document.getElementById("prevBtn").onclick = () => goTo(pos - 1);
document.getElementById("nextBtn").onclick = () => goTo(pos + 1);
document.getElementById("zonePrev").onclick = () => goTo(pos - 1);
document.getElementById("zoneNext").onclick = () => goTo(pos + 1);
document.getElementById("coverCard").onclick = (e) => {{ if (e.target.id !== "coverActionBtn") document.getElementById("coverActionBtn").click(); }};
document.getElementById("pageSelect").onchange = (e) => goTo(e.target.value);
document.getElementById("pageSlider").oninput = (e) => goTo(e.target.value);
bookEl.addEventListener("wheel", (e) => {{
  e.preventDefault();
  const r = bookEl.getBoundingClientRect(), mx = e.clientX - (r.left + r.width / 2), my = e.clientY - (r.top + r.height / 2);
  const old = inZoom; inZoom = Math.max(1, Math.min(8, inZoom * (e.deltaY < 0 ? 1.2 : 1 / 1.2)));
  const rt = inZoom / old; inPX = mx - (mx - inPX) * rt; inPY = my - (my - inPY) * rt; applyInZoom();
}}, {{ passive: false }});
let tx = 0;
document.getElementById("bookArena").addEventListener("touchstart", (e) => {{
  if (e.touches.length === 2) inPinch = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY);
  else if (e.touches.length === 1) {{ if (inZoom > 1) {{ inDrag = true; inDX = e.touches[0].clientX - inPX; inDY = e.touches[0].clientY - inPY; }} else tx = e.touches[0].clientX; }}
}}, {{ passive: true }});
document.getElementById("bookArena").addEventListener("touchmove", (e) => {{
  if (e.touches.length === 2) {{ const nd = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY); if (inPinch > 0) {{ inZoom *= nd / inPinch; applyInZoom(); }} inPinch = nd; }}
  else if (e.touches.length === 1 && inDrag && inZoom > 1) {{ inPX = e.touches[0].clientX - inDX; inPY = e.touches[0].clientY - inDY; applyInZoom(); }}
}}, {{ passive: true }});
document.getElementById("bookArena").addEventListener("touchend", (e) => {{
  inDrag = false; inPinch = 0;
  if (inZoom <= 1 && tx && e.changedTouches.length === 1) {{ const dx = e.changedTouches[0].clientX - tx; if (Math.abs(dx) > 48) goTo(pos + (dx < 0 ? 1 : -1)); }}
  tx = 0;
}}, {{ passive: true }});

let zoom = 1, pX = 0, pY = 0, drag = false, dX = 0, dY = 0, pDist = 0;
const fsModal = document.getElementById("fsModal"), fsLayer = document.getElementById("fsZoomLayer"), fsVP = document.getElementById("fsViewport");
function applyZ() {{
  zoom = Math.max(1, Math.min(8, zoom));
  if (zoom <= 1.01) {{ zoom = 1; pX = 0; pY = 0; }}
  fsLayer.style.transform = `translate(${{pX}}px, ${{pY}}px) scale(${{zoom}})`;
  document.getElementById("zoomPct").textContent = `${{Math.round(zoom * 100)}}%`;
}}
function openFS(z = 1) {{ if (!SHEETS.length) return; if (pos <= 0 || pos > SHEETS.length) pos = 1; fsModal.classList.add("open"); zoom = z; pX = 0; pY = 0; applyZ(); paintPos(pos); }}
function closeFS() {{ fsModal.classList.remove("open"); }}
document.getElementById("fullscreenBtn").onclick = () => openFS(1);
document.getElementById("ctrlZoomBtn").onclick = () => openFS(1);
bookEl.ondblclick = () => openFS(2.5);
document.getElementById("fsCloseBtn").onclick = closeFS;
document.getElementById("fsPrevBtn").onclick = () => {{ zoom = 1; applyZ(); goTo(Math.max(1, pos - 1)); }};
document.getElementById("fsNextBtn").onclick = () => {{ zoom = 1; applyZ(); goTo(Math.min(SHEETS.length, pos + 1)); }};
document.getElementById("zoomInBtn").onclick = () => {{ zoom *= 1.35; applyZ(); }};
document.getElementById("zoomOutBtn").onclick = () => {{ zoom /= 1.35; applyZ(); }};
document.getElementById("zoom2xBtn").onclick = () => {{ zoom = 2; pX = 0; pY = 0; applyZ(); }};
document.getElementById("zoom4xBtn").onclick = () => {{ zoom = 4; pX = 0; pY = 0; applyZ(); }};
document.getElementById("zoom8xBtn").onclick = () => {{ zoom = 8; pX = 0; pY = 0; applyZ(); }};
document.getElementById("zoomResetBtn").onclick = () => {{ zoom = 1; pX = 0; pY = 0; applyZ(); }};
fsVP.addEventListener("wheel", (e) => {{
  e.preventDefault();
  const r = fsVP.getBoundingClientRect(), mx = e.clientX - (r.left + r.width / 2), my = e.clientY - (r.top + r.height / 2);
  const o = zoom; zoom = Math.max(1, Math.min(8, zoom * (e.deltaY < 0 ? 1.22 : 1 / 1.22)));
  const rt = zoom / o; pX = mx - (mx - pX) * rt; pY = my - (my - pY) * rt; applyZ();
}}, {{ passive: false }});
fsVP.addEventListener("mousedown", (e) => {{ drag = true; dX = e.clientX - pX; dY = e.clientY - pY; }});
window.addEventListener("mousemove", (e) => {{ if (drag && zoom > 1) {{ pX = e.clientX - dX; pY = e.clientY - dY; applyZ(); }} }});
window.addEventListener("mouseup", () => {{ drag = false; }});
fsVP.addEventListener("touchstart", (e) => {{
  if (e.touches.length === 2) pDist = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY);
  else if (e.touches.length === 1 && zoom > 1) {{ drag = true; dX = e.touches[0].clientX - pX; dY = e.touches[0].clientY - pY; }}
}}, {{ passive: true }});
fsVP.addEventListener("touchmove", (e) => {{
  if (e.touches.length === 2) {{ const nd = Math.hypot(e.touches[0].clientX - e.touches[1].clientX, e.touches[0].clientY - e.touches[1].clientY); if (pDist > 0) {{ zoom *= nd / pDist; applyZ(); }} pDist = nd; }}
  else if (e.touches.length === 1 && drag && zoom > 1) {{ pX = e.touches[0].clientX - dX; pY = e.touches[0].clientY - dY; applyZ(); }}
}}, {{ passive: true }});
fsVP.addEventListener("touchend", () => {{ drag = false; pDist = 0; }});

function waOpen(msg) {{
  const base = CFG.studioWhatsapp ? `https://wa.me/${{CFG.studioWhatsapp}}` : "https://wa.me/";
  window.open(`${{base}}?text=${{encodeURIComponent(msg)}}`, "_blank");
}}

// ---- Mobile & PC Voice Message Recorder (Zero-Server 24/7 Cloud!) ----
let pendingVoice = null; // {{ blob, file, filename, duration }}
let pendingVoiceUrl = "";
let mediaRec = null, recStream = null, recChunks = [], recStartMs = 0, recTimer = null;
const vRecBtn = document.getElementById("voiceRecBtn");
const vTimer = document.getElementById("voiceTimer");
const vFileBtn = document.getElementById("voiceFileBtn");
const vFileInp = document.getElementById("voiceFileInput");
const vHint = document.getElementById("voiceHint");
const vPrevBox = document.getElementById("voicePreviewBox");
const vPrevAud = document.getElementById("voicePreviewAudio");
const vDurTag = document.getElementById("voiceDurTag");
const vDlBtn = document.getElementById("voiceDlBtn");
const vClrBtn = document.getElementById("voiceClearBtn");
const sendWaBtn = document.getElementById("sendWaCmtBtn");
const waHintLbl = document.getElementById("waHintLbl");

function fmtDur(sec) {{
  const s = Math.max(0, Math.round(Number(sec || 0)));
  return `${{Math.floor(s / 60)}}:${{String(s % 60).padStart(2, "0")}}`;
}}
function clearPendingVoice() {{
  pendingVoice = null;
  if (pendingVoiceUrl) {{ try {{ URL.revokeObjectURL(pendingVoiceUrl); }} catch (_) {{}} pendingVoiceUrl = ""; }}
  vPrevAud.removeAttribute("src"); vPrevAud.load();
  vPrevBox.classList.add("hidden"); vDurTag.textContent = "0:00";
  vHint.textContent = "வாய்ஸில் சொல்லலாம்";
  vRecBtn.textContent = "🎙 Record Voice"; vRecBtn.classList.remove("recording");
  vTimer.classList.add("hidden");
  sendWaBtn.textContent = "💬 Send via WhatsApp";
  vFileInp.value = "";
}}
function setPendingVoice(blob, filename, durationSec) {{
  clearPendingVoice();
  const file = new File([blob], filename, {{ type: blob.type || "audio/mp4" }});
  pendingVoice = {{ blob, file, filename, duration: Math.max(0, Math.round(Number(durationSec || 0))) }};
  pendingVoiceUrl = URL.createObjectURL(blob);
  vPrevAud.src = pendingVoiceUrl;
  vDurTag.textContent = fmtDur(pendingVoice.duration);
  vPrevBox.classList.remove("hidden");
  vHint.textContent = "✔ Voice ready! Send to studio";
  vRecBtn.textContent = "↻ Re-record";
  sendWaBtn.textContent = "💬 Send Voice on WhatsApp";
  vPrevAud.onloadedmetadata = () => {{
    if (isFinite(vPrevAud.duration) && vPrevAud.duration > 0) {{
      pendingVoice.duration = Math.max(1, Math.round(vPrevAud.duration));
      vDurTag.textContent = fmtDur(pendingVoice.duration);
    }}
  }};
}}
function pickAudioMime() {{
  if (typeof MediaRecorder === "undefined") return "";
  for (const m of ["audio/mp4", "audio/webm;codecs=opus", "audio/webm", "audio/ogg;codecs=opus", "audio/ogg"]) {{
    try {{ if (MediaRecorder.isTypeSupported && MediaRecorder.isTypeSupported(m)) return m; }} catch (_) {{}}
  }}
  return "";
}}
function extForMime(m) {{
  const s = String(m || "").toLowerCase();
  if (s.includes("mp4") || s.includes("m4a") || s.includes("aac")) return ".m4a";
  if (s.includes("ogg")) return ".ogg";
  if (s.includes("wav")) return ".wav";
  if (s.includes("mpeg") || s.includes("mp3")) return ".mp3";
  return ".webm";
}}
function stopRecTracks() {{
  if (recTimer) {{ clearInterval(recTimer); recTimer = null; }}
  if (recStream) {{ try {{ recStream.getTracks().forEach((t) => t.stop()); }} catch (_) {{}} recStream = null; }}
  vRecBtn.classList.remove("recording");
  vTimer.classList.add("hidden");
  setTimeout(() => {{ micGuardActive = false; }}, 700);
}}
function downloadVoiceFile(v) {{
  const a = document.createElement("a");
  a.href = pendingVoiceUrl;
  a.download = v.filename;
  document.body.appendChild(a);
  a.click();
  setTimeout(() => a.remove(), 200);
}}

vRecBtn.onclick = async () => {{
  if (mediaRec && mediaRec.state === "recording") {{
    mediaRec.stop();
    return;
  }}
  if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia || typeof MediaRecorder === "undefined") {{
    vHint.textContent = "Mic unsupported — tap '📁 Audio'";
    return;
  }}
  try {{
    micGuardActive = true;
    clearShield();
    recStream = await navigator.mediaDevices.getUserMedia({{ audio: true }});
    const mime = pickAudioMime();
    recChunks = [];
    mediaRec = mime ? new MediaRecorder(recStream, {{ mimeType: mime }}) : new MediaRecorder(recStream);
    const chosen = mediaRec.mimeType || mime || "audio/webm";
    mediaRec.ondataavailable = (ev) => {{ if (ev.data && ev.data.size > 0) recChunks.push(ev.data); }};
    mediaRec.onstop = () => {{
      const durSec = Math.max(1, Math.round((Date.now() - recStartMs) / 1000));
      stopRecTracks();
      const blob = new Blob(recChunks, {{ type: chosen }});
      recChunks = [];
      if (blob.size < 200) {{ vHint.textContent = "Too short — try again"; vRecBtn.textContent = "🎙 Record Voice"; return; }}
      const safeLbl = posLabel(pos).replace(/[^A-Za-z0-9]+/g, "_");
      setPendingVoice(blob, `voice_${{safeLbl}}_${{Date.now()}}${{extForMime(chosen)}}`, durSec);
    }};
    recStartMs = Date.now();
    mediaRec.start(250);
    vRecBtn.textContent = "⏹ Stop";
    vRecBtn.classList.add("recording");
    vTimer.textContent = "● 0:00";
    vTimer.classList.remove("hidden");
    vHint.textContent = "Listening... பேசவும்";
    recTimer = setInterval(() => {{
      const sec = Math.floor((Date.now() - recStartMs) / 1000);
      vTimer.textContent = `● ${{fmtDur(sec)}}`;
      if (sec >= 180 && mediaRec && mediaRec.state === "recording") mediaRec.stop();
    }}, 300);
  }} catch (_) {{
    stopRecTracks();
    vHint.textContent = "Mic blocked — tap '📁 Audio'";
  }}
}};
vFileBtn.onclick = () => {{ micGuardActive = true; clearShield(); vFileInp.click(); setTimeout(() => {{ micGuardActive = false; }}, 1200); }};
vFileInp.onchange = () => {{
  const f = vFileInp.files && vFileInp.files[0];
  if (!f) return;
  setPendingVoice(f, f.name || `voice_${{Date.now()}}.m4a`, 0);
}};
vDlBtn.onclick = () => {{ if (pendingVoice) downloadVoiceFile(pendingVoice); }};
vClrBtn.onclick = clearPendingVoice;

sendWaBtn.onclick = async () => {{
  if (mediaRec && mediaRec.state === "recording") {{
    vHint.textContent = "Tap '⏹ Stop' first";
    return;
  }}
  const lbl = posLabel(pos);
  const txt = document.getElementById("commentInput").value.trim();
  const bodyMsg = `Album Correction - ${{CFG.title}}\\n${{lbl}}${{txt ? ": " + txt : ""}}${{pendingVoice ? " (🎙 Voice " + fmtDur(pendingVoice.duration) + ")" : ""}}`;
  if (pendingVoice) {{
    // 1) Best experience on Android/iOS: native share sheet sends ACTUAL audio file to WhatsApp!
    try {{
      if (navigator.canShare && navigator.canShare({{ files: [pendingVoice.file] }})) {{
        await navigator.share({{ title: `${{CFG.title}} - ${{lbl}}`, text: bodyMsg, files: [pendingVoice.file] }});
        waHintLbl.textContent = "✔ Voice shared! Choose WhatsApp → Send";
        return;
      }}
    }} catch (err) {{
      if (err && err.name === "AbortError") return;
    }}
    // 2) PC / fallback: download audio file AND open pre-filled WhatsApp chat
    downloadVoiceFile(pendingVoice);
    waHintLbl.textContent = `✔ Saved ${{pendingVoice.filename}} — attach it in WhatsApp & send!`;
    waOpen(bodyMsg);
    return;
  }}
  waOpen(bodyMsg || `Album Correction - ${{CFG.title}}\\n${{lbl}}`);
}};
document.getElementById("approveWaBtn").onclick = () => {{
  waOpen(`✔ OK / Print Approved!\\nAlbum: ${{CFG.title}} (${{SHEETS.length}} Sheets)`);
}};

try {{
  if (sessionStorage.getItem(SESSION_KEY) === CFG.pinHash) unlockUI();
}} catch (_) {{}}
</script>
</body>
</html>
"""


class GitHubAlbumPublisher:
    """Publishes, incrementally updates, and closes 24/7 Cloud 3D Flipbooks via GitHub Contents API."""

    def __init__(self, cfg: Optional[Dict[str, Any]] = None) -> None:
        if not _HAS_REQUESTS:
            raise RuntimeError("Missing package 'requests'. Install with: pip install requests")
        c = cfg if cfg is not None else load_github_config()
        self.cfg = c
        self.owner = str(c.get("github_username") or "").strip()
        self.repo = str(c.get("repo_name") or "").strip()
        self.branch = str(c.get("branch") or "main").strip() or "main"
        self._pat = str(c.get("github_pat") or "").strip()

    def _headers(self) -> Dict[str, str]:
        h = {
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        }
        if self._pat:
            h["Authorization"] = f"Bearer {self._pat}"
        return h

    def _get_sha(self, repo_path: str) -> Optional[str]:
        r = requests.get(
            f"{API_ROOT}/repos/{self.owner}/{self.repo}/contents/{repo_path}",
            headers=self._headers(),
            params={"ref": self.branch},
            timeout=20,
        )
        if r.status_code == 200:
            data = r.json()
            if isinstance(data, dict):
                return data.get("sha")
        return None

    def _put_bytes(self, content: bytes, repo_path: str, message: str) -> Dict[str, Any]:
        b64 = base64.b64encode(content).decode("ascii")
        payload: Dict[str, Any] = {
            "message": message,
            "content": b64,
            "branch": self.branch,
        }
        sha = self._get_sha(repo_path)
        if sha:
            payload["sha"] = sha
        r = requests.put(
            f"{API_ROOT}/repos/{self.owner}/{self.repo}/contents/{repo_path}",
            headers=self._headers(),
            json=payload,
            timeout=90,
        )
        if r.status_code not in (200, 201):
            try:
                msg = r.json().get("message", r.text[:180])
            except Exception:
                msg = r.text[:180]
            return {"ok": False, "error": f"GitHub upload failed ({r.status_code}) for {repo_path}: {msg}"}
        return {"ok": True, "path": repo_path}

    def _list_dir(self, repo_dir: str) -> List[Dict[str, Any]]:
        r = requests.get(
            f"{API_ROOT}/repos/{self.owner}/{self.repo}/contents/{repo_dir}",
            headers=self._headers(),
            params={"ref": self.branch},
            timeout=20,
        )
        if r.status_code == 200 and isinstance(r.json(), list):
            return r.json()
        return []

    def _delete_path(self, repo_path: str, sha: str, message: str) -> bool:
        r = requests.delete(
            f"{API_ROOT}/repos/{self.owner}/{self.repo}/contents/{repo_path}",
            headers=self._headers(),
            json={"message": message, "sha": sha, "branch": self.branch},
            timeout=30,
        )
        return r.status_code == 200

    def _get_json_file(self, repo_path: str) -> Tuple[Optional[Dict[str, Any]], Optional[str]]:
        r = requests.get(
            f"{API_ROOT}/repos/{self.owner}/{self.repo}/contents/{repo_path}",
            headers=self._headers(),
            params={"ref": self.branch},
            timeout=20,
        )
        if r.status_code != 200:
            return None, None
        meta = r.json()
        if not isinstance(meta, dict):
            return None, None
        raw = base64.b64decode(meta.get("content") or b"").decode("utf-8", errors="ignore")
        try:
            data = json.loads(raw)
            return (data if isinstance(data, dict) else None), meta.get("sha")
        except Exception:
            return None, meta.get("sha")

    def _upsert_cloud_registry(
        self,
        proj: Dict[str, Any],
        slug: str,
        *,
        active: bool,
        sheet_count: int = 0,
        has_cover: bool = False,
        live_url: str = "",
    ) -> None:
        """Update ONLY this project's entry in GitHub `albums/projects.json` (never touches others)."""
        try:
            data, _sha = self._get_json_file("albums/projects.json")
            if not isinstance(data, dict) or not isinstance(data.get("projects"), dict):
                data = {"updated_at": "", "projects": {}}
            projects = data.setdefault("projects", {})
            prev = projects.get(slug) if isinstance(projects.get(slug), dict) else {}
            pin_hash = _sha256_hex(f"{slug}::{proj.get('pin', '1234')}")
            entry = {
                **prev,
                "project_id": str(proj.get("project_id") or prev.get("project_id") or slug),
                "slug": slug,
                "title": str(proj.get("event_title") or proj.get("client_name") or prev.get("title") or slug),
                "sheet_count": int(sheet_count if sheet_count else prev.get("sheet_count") or 0),
                "has_cover": bool(has_cover or prev.get("has_cover", False)),
                "pin_hash": pin_hash if proj.get("pin") else prev.get("pin_hash", pin_hash),
                "active": bool(active),
                "cloud_url": live_url or prev.get("cloud_url") or compute_album_live_url(slug, self.cfg),
                "created_at": str(prev.get("created_at") or proj.get("created_at") or storage.now_iso()),
                "closed_message": str(
                    prev.get("closed_message")
                    or "This album preview has been stopped by the studio. Contact the studio to reopen it."
                ),
            }
            projects[slug] = entry
            data["updated_at"] = storage.now_iso()
            payload = (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
            self._put_bytes(
                payload,
                "albums/projects.json",
                f"Registry update: {slug} ({'open' if active else 'closed'})",
            )
        except Exception:
            pass

    def publish_album(
        self,
        proj: Dict[str, Any],
        *,
        studio_whatsapp: str = "",
        on_progress: Optional[Callable[[int, int, str], None]] = None,
    ) -> Dict[str, Any]:
        if not self.owner or not self.repo or not self._pat:
            return {"ok": False, "error": "GitHub config missing. Configure Username, Repo & PAT in AR Frame > GitHub Settings."}
        slug = storage.slugify(proj.get("slug") or "")
        sheets = storage.scan_output_sheets(str(proj.get("output_dir") or ""))
        if not sheets:
            return {"ok": False, "error": "No .jpg/.jpeg sheets found in Output Sheets Folder."}

        # HARD OVERWRITE GUARD: never clobber an existing customer's cloud folder
        # when publishing a project that has never been cloud-published before!
        already_mine = bool(proj.get("cloud_published") or proj.get("cloud_published_at"))
        if not already_mine:
            existing_sha = self._get_sha(f"albums/{slug}/index.html")
            if existing_sha:
                return {
                    "ok": False,
                    "error": (
                        f"Cloud folder 'albums/{slug}/' ALREADY exists for another customer!\n\n"
                        "Refusing to overwrite their link & photos.\n"
                        "Click '+ Save As New' to get a unique URL Slug and publish safely."
                    ),
                }

        build_dir = os.path.join(CLOUD_DIR, slug, "sheets")
        os.makedirs(build_dir, exist_ok=True)
        old_hashes: Dict[str, str] = dict(proj.get("cloud_sheet_hashes") or {})
        new_hashes: Dict[str, str] = {}
        sheets_meta: List[Dict[str, Any]] = []
        wm_on = bool(proj.get("watermark_enabled", False))
        studio = str(proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME)
        cover_info = storage.find_cover_sheet(str(proj.get("output_dir") or ""))
        cover_meta: Dict[str, Any] = {"has_cover": False}
        total_steps = len(sheets) + (2 if cover_info else 0) + 1
        uploaded_cnt = 0
        skipped_cnt = 0

        # Split cover spread -> RIGHT half = cover_front.jpg (First Pad), LEFT half = cover_back.jpg (Last Pad)
        valid_names = set()
        if cover_info:
            cov_hashes = {}
            for side_name, dst_fn in (("front", "cover_front.jpg"), ("back", "cover_back.jpg")):
                valid_names.add(dst_fn)
                cov_dst = os.path.join(build_dir, dst_fn)
                if on_progress:
                    on_progress(0, total_steps, f"Splitting cover ({side_name} 12x18 pad)...")
                with Image.open(cover_info["path"]) as raw_cov:
                    full_cov = ImageOps.exif_transpose(raw_cov).convert("RGB")
                    half_cov = watermark.crop_cover_half_image(full_cov, side_name)
                    if max(half_cov.size) > CLOUD_MAX_DIM:
                        half_cov.thumbnail((CLOUD_MAX_DIM, CLOUD_MAX_DIM), Image.Resampling.LANCZOS)
                    half_cov.save(cov_dst, format="JPEG", quality=CLOUD_JPEG_QUALITY, optimize=True, progressive=True)
                if wm_on:
                    wm_cp = watermark.render_watermarked_preview(cov_dst, studio, enabled=True)
                    if wm_cp and os.path.isfile(wm_cp):
                        with Image.open(wm_cp) as wim:
                            wim.convert("RGB").save(cov_dst, format="JPEG", quality=CLOUD_JPEG_QUALITY, optimize=True, progressive=True)
                cdig = _file_sha1(cov_dst)
                new_hashes[dst_fn] = cdig
                cov_hashes[side_name] = cdig[:12]
                if old_hashes.get(dst_fn) == cdig:
                    skipped_cnt += 1
                    continue
                with open(cov_dst, "rb") as fh:
                    cres = self._put_bytes(fh.read(), f"albums/{slug}/sheets/{dst_fn}", f"Cloud album cover ({side_name}): {slug}")
                if not cres.get("ok"):
                    return cres
                uploaded_cnt += 1
            cover_meta = {
                "has_cover": True,
                "front": "cover_front.jpg",
                "front_hash": cov_hashes.get("front", ""),
                "back": "cover_back.jpg",
                "back_hash": cov_hashes.get("back", ""),
            }

        for idx, sh in enumerate(sheets, start=1):
            fname = f"{idx:03d}.jpg"
            valid_names.add(fname)
            local_jpg = os.path.join(build_dir, fname)
            if on_progress:
                on_progress(idx - 1, total_steps, f"Preparing sheet {idx}/{len(sheets)}...")
            _, digest = prepare_cloud_sheet_jpeg(
                sh["path"], local_jpg, studio, watermark_enabled=wm_on,
            )
            new_hashes[fname] = digest
            sheets_meta.append({
                "index": idx,
                "label": sh["label"],
                "file": fname,
                "hash": digest[:12],
            })
            if old_hashes.get(fname) == digest:
                skipped_cnt += 1
                continue
            if on_progress:
                on_progress(idx - 1, total_steps, f"Uploading {idx}/{len(sheets)} to cloud...")
            with open(local_jpg, "rb") as fh:
                res = self._put_bytes(fh.read(), f"albums/{slug}/sheets/{fname}", f"Cloud flipbook sheet: {slug}/{fname}")
            if not res.get("ok"):
                return res
            uploaded_cnt += 1

        # Upload self-contained index.html
        if on_progress:
            on_progress(len(sheets), total_steps, "Publishing permanent 3D Flipbook page...")
        html_doc = build_cloud_flipbook_html(proj, sheets_meta, studio_whatsapp=studio_whatsapp, cover_meta=cover_meta)
        res_html = self._put_bytes(
            html_doc.encode("utf-8"),
            f"albums/{slug}/index.html",
            f"Publish 3D Flipbook: {slug}",
        )
        if not res_html.get("ok"):
            return res_html

        # Delete stale extra sheets if album shrunk
        remote_sheets = self._list_dir(f"albums/{slug}/sheets")
        for item in remote_sheets:
            nm = item.get("name", "")
            if nm and nm not in valid_names and item.get("sha"):
                self._delete_path(f"albums/{slug}/sheets/{nm}", item["sha"], f"Remove stale sheet: {slug}/{nm}")

        live_url = compute_album_live_url(slug, self.cfg)
        self._upsert_cloud_registry(
            proj,
            slug,
            active=True,
            sheet_count=len(sheets),
            has_cover=bool(cover_info),
            live_url=live_url,
        )
        storage.update_cloud_state(
            proj["slug"],
            cloud_published=True,
            cloud_url=live_url,
            cloud_sheet_hashes=new_hashes,
            cloud_published_at=storage.now_iso(),
        )
        if on_progress:
            on_progress(total_steps, total_steps, f"Live 24/7! ({uploaded_cnt} uploaded, {skipped_cnt} unchanged)")
        return {
            "ok": True,
            "cloud_url": live_url,
            "uploaded": uploaded_cnt,
            "skipped": skipped_cnt,
            "total": len(sheets),
        }

    def close_album(
        self,
        proj: Dict[str, Any],
        *,
        on_progress: Optional[Callable[[str], None]] = None,
    ) -> Dict[str, Any]:
        """Close permanent cloud link: delete all sheet JPEGs & show 'Closed by Studio' page."""
        if not self.owner or not self.repo or not self._pat:
            return {"ok": False, "error": "GitHub config missing."}
        slug = storage.slugify(proj.get("slug") or "")
        removed = 0
        remote_sheets = self._list_dir(f"albums/{slug}/sheets")
        for item in remote_sheets:
            nm = item.get("name", "")
            sha = item.get("sha", "")
            if nm and sha:
                if on_progress:
                    on_progress(f"Removing {nm} from cloud...")
                if self._delete_path(f"albums/{slug}/sheets/{nm}", sha, f"Close flipbook sheet: {slug}/{nm}"):
                    removed += 1

        if on_progress:
            on_progress("Replacing page with Closed notice...")
        closed_html = build_closed_html(
            str(proj.get("event_title") or slug),
            str(proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME),
        )
        self._put_bytes(closed_html.encode("utf-8"), f"albums/{slug}/index.html", f"Close 3D Flipbook: {slug}")

        self._upsert_cloud_registry(
            proj,
            slug,
            active=False,
            live_url=str(proj.get("cloud_url") or compute_album_live_url(slug, self.cfg)),
        )
        storage.update_cloud_state(
            proj["slug"],
            cloud_published=False,
            cloud_sheet_hashes={},
            cloud_closed_at=storage.now_iso(),
        )
        return {"ok": True, "removed_sheets": removed}
