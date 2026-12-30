"""Multi-Project Permanent 3D Flipbook Publisher & Registry Manager.

Drop-in module for the Windows PC THAANVI Album Studio Client Portal.
Fixes the overwrite bug where creating a New Project with the same event name
(e.g., "Puberty") reused `albums/puberty/` and replaced the previous customer's
photos, link, and PIN.

Key guarantees:
  1. EVERY New Project gets a UNIQUE permanent `project_id` and `slug`:
       e.g., "puberty-20261230-a7f3"
     Two projects with the same title NEVER collide.
  2. HARD GUARDRAIL: `register_project()` raises ValueError if you try to
     overwrite an existing `slug` with a different `project_id`.
  3. Each project stores its OWN:
       - `project_id`, `slug`, `title`, `sheet_count`, `pin_hash`
       - `active` (`True` = open 24/7, `False` = stopped by studio)
       - `cloud_url`  -> https://dvyarun22.github.io/lakshu_remote2/albums/<slug>/
       - `normal_url` -> http://<lan_or_tailscale_ip>:8765/flipbook/<slug>/
  4. Stopping or reopening one customer's project NEVER affects any other customer.
  5. Works completely offline/shut-down on Cloud (GitHub Pages) AND locally on Normal link.
"""

from __future__ import annotations

import base64
import datetime
import hashlib
import json
import os
import re
import secrets
import shutil
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

CLOUD_BASE_DEFAULT = "https://dvyarun22.github.io/lakshu_remote2/albums"
DEFAULT_CLOSED_MSG = (
    "This album preview has been stopped by Lakshu Trendz Cinematography. "
    "Contact the studio to reopen it."
)


def _utc_now_iso() -> str:
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def slugify_title(title: str) -> str:
    s = re.sub(r"[^a-zA-Z0-9]+", "-", str(title or "").strip().lower()).strip("-")
    return (s[:28].rstrip("-")) or "album"


def hash_pin(pin: str) -> str:
    return hashlib.sha256(str(pin or "").strip().encode("utf-8")).hexdigest()


def generate_pin(digits: int = 4) -> str:
    n = max(4, min(6, int(digits)))
    return "".join(str(secrets.randbelow(10)) for _ in range(n))


def generate_unique_project_slug(
    title: str,
    existing_slugs: set[str] | list[str] | dict[str, Any] = (),
) -> str:
    """Create a guaranteed-unique permanent slug for a NEW Flipbook project."""
    base = slugify_title(title)
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d")
    taken = {str(x).lower() for x in (existing_slugs.keys() if isinstance(existing_slugs, dict) else existing_slugs)}
    for _ in range(50):
        tok = secrets.token_hex(2)
        cand = f"{base}-{stamp}-{tok}"
        if cand.lower() not in taken:
            return cand
    return f"{base}-{stamp}-{secrets.token_hex(4)}"


class FlipbookProjectManager:
    """Manages isolated local + cloud 3D Flipbook projects under `<base_dir>/albums/`."""

    def __init__(
        self,
        base_dir: str | Path,
        *,
        cloud_base_url: str = CLOUD_BASE_DEFAULT,
        normal_base_url: str = "",
    ) -> None:
        self.base_dir = Path(base_dir)
        self.albums_dir = self.base_dir / "albums"
        self.registry_path = self.albums_dir / "projects.json"
        self.cloud_base_url = cloud_base_url.rstrip("/")
        self.normal_base_url = normal_base_url.rstrip("/")

    def load_registry(self) -> dict[str, Any]:
        if not self.registry_path.is_file():
            return {"updated_at": _utc_now_iso(), "projects": {}}
        try:
            data = json.loads(self.registry_path.read_text(encoding="utf-8"))
            if isinstance(data, dict) and isinstance(data.get("projects"), dict):
                return data
        except Exception:
            pass
        return {"updated_at": _utc_now_iso(), "projects": {}}

    def save_registry(self, data: dict[str, Any]) -> None:
        self.albums_dir.mkdir(parents=True, exist_ok=True)
        data["updated_at"] = _utc_now_iso()
        tmp = self.registry_path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        os.replace(tmp, self.registry_path)

    def create_new_project(
        self,
        title: str,
        *,
        pin: str | None = None,
        sheet_count: int = 0,
        has_cover: bool = False,
        closed_message: str = DEFAULT_CLOSED_MSG,
    ) -> dict[str, Any]:
        """ALWAYS creates a brand-new isolated project with its own unique slug & PIN."""
        reg = self.load_registry()
        projects = reg.setdefault("projects", {})
        slug = generate_unique_project_slug(title, projects)
        actual_pin = str(pin).strip() if pin else generate_pin(4)
        proj_dir = self.albums_dir / slug
        (proj_dir / "sheets").mkdir(parents=True, exist_ok=True)

        entry: dict[str, Any] = {
            "project_id": slug,
            "slug": slug,
            "title": str(title or slug).strip(),
            "sheet_count": int(sheet_count or 0),
            "has_cover": bool(has_cover),
            "pin_hash": hash_pin(actual_pin),
            "active": True,
            "cloud_url": f"{self.cloud_base_url}/{slug}/",
            "normal_url": f"{self.normal_base_url}/flipbook/{slug}/" if self.normal_base_url else "",
            "created_at": _utc_now_iso(),
            "closed_message": closed_message,
        }
        projects[slug] = entry
        self.save_registry(reg)

        # Save local private project manifest (includes plain PIN for studio reference only; NEVER commit to GitHub!)
        local_meta = {**entry, "pin": actual_pin}
        (proj_dir / "project_meta.json").write_text(
            json.dumps(local_meta, indent=2, ensure_ascii=False) + "\n",
            encoding="utf-8",
        )
        return local_meta

    def register_project_safe(self, entry: dict[str, Any]) -> dict[str, Any]:
        """Register or update a project ONLY if project_id matches existing entry (prevents overwrite!)."""
        slug = str(entry.get("slug") or "").strip()
        project_id = str(entry.get("project_id") or slug).strip()
        if not re.fullmatch(r"[A-Za-z0-9_\-]+", slug):
            raise ValueError(f"Invalid flipbook slug: {slug!r}")
        reg = self.load_registry()
        projects = reg.setdefault("projects", {})
        existing = projects.get(slug)
        if existing is not None and str(existing.get("project_id") or slug) != project_id:
            raise ValueError(
                f"Refusing to overwrite existing project '{slug}' "
                f"(existing project_id={existing.get('project_id')!r}, new={project_id!r}). "
                f"Call create_new_project() or generate_unique_project_slug() first!"
            )
        clean_entry = {k: v for k, v in entry.items() if k != "pin"}
        clean_entry["slug"] = slug
        clean_entry["project_id"] = project_id
        clean_entry.setdefault("active", True)
        clean_entry.setdefault("cloud_url", f"{self.cloud_base_url}/{slug}/")
        clean_entry.setdefault(
            "normal_url",
            f"{self.normal_base_url}/flipbook/{slug}/" if self.normal_base_url else "",
        )
        clean_entry.setdefault("closed_message", DEFAULT_CLOSED_MSG)
        projects[slug] = clean_entry
        self.save_registry(reg)
        return clean_entry

    def set_project_active(self, slug: str, active: bool, closed_message: str = "") -> dict[str, Any]:
        """Stop (`active=False`) or re-open (`active=True`) ONE project without affecting others."""
        if not re.fullmatch(r"[A-Za-z0-9_\-]+", str(slug or "")):
            raise ValueError(f"Invalid project slug: {slug!r}")
        reg = self.load_registry()
        projects = reg.setdefault("projects", {})
        if slug not in projects:
            raise KeyError(f"Flipbook project not found: {slug}")
        projects[slug]["active"] = bool(active)
        if closed_message:
            projects[slug]["closed_message"] = closed_message
        self.save_registry(reg)
        return dict(projects[slug])

    def list_projects(self, active_only: bool = False) -> list[dict[str, Any]]:
        reg = self.load_registry()
        items = list((reg.get("projects") or {}).values())
        if active_only:
            items = [x for x in items if x.get("active") is not False]
        items.sort(key=lambda x: str(x.get("created_at") or ""), reverse=True)
        return items

    def delete_project_sheets(self, slug: str) -> bool:
        """Stop a project and delete its local sheets directory."""
        if not re.fullmatch(r"[A-Za-z0-9_\-]+", str(slug or "")):
            raise ValueError(f"Invalid project slug: {slug!r}")
        self.set_project_active(slug, False)
        sheets_dir = self.albums_dir / slug / "sheets"
        if sheets_dir.is_dir():
            shutil.rmtree(sheets_dir)
            return True
        return False


def github_update_project_status(
    *,
    owner: str,
    repo: str,
    token: str,
    slug: str,
    active: bool,
    closed_message: str = DEFAULT_CLOSED_MSG,
    branch: str = "main",
) -> dict[str, Any]:
    """Remotely stop or re-open a single project's permanent Cloud link via GitHub Contents API."""
    if not re.fullmatch(r"[A-Za-z0-9_\-]+", slug):
        raise ValueError(f"Invalid slug: {slug!r}")
    api_url = f"https://api.github.com/repos/{owner}/{repo}/contents/albums/projects.json?ref={branch}"
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "Content-Type": "application/json",
        "User-Agent": "ThaanviAlbumStudio",
    }
    req = urllib.request.Request(api_url, headers=headers, method="GET")
    with urllib.request.urlopen(req, timeout=20) as resp:
        meta = json.loads(resp.read().decode("utf-8"))
    sha = meta["sha"]
    raw_json = base64.b64decode(meta["content"]).decode("utf-8")
    data = json.loads(raw_json)
    projects = data.setdefault("projects", {})
    if slug not in projects:
        raise KeyError(f"Project '{slug}' not found in cloud albums/projects.json")
    projects[slug]["active"] = bool(active)
    if closed_message:
        projects[slug]["closed_message"] = closed_message
    data["updated_at"] = _utc_now_iso()
    new_bytes = (json.dumps(data, indent=2, ensure_ascii=False) + "\n").encode("utf-8")

    put_url = f"https://api.github.com/repos/{owner}/{repo}/contents/albums/projects.json"
    body = json.dumps({
        "message": f"Flipbook '{slug}' -> {'open' if active else 'stop'}",
        "content": base64.b64encode(new_bytes).decode("ascii"),
        "sha": sha,
        "branch": branch,
    }).encode("utf-8")
    put_req = urllib.request.Request(put_url, data=body, headers=headers, method="PUT")
    try:
        with urllib.request.urlopen(put_req, timeout=20) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        raise RuntimeError(f"GitHub API error {exc.code}: {exc.read().decode('utf-8', 'ignore')}") from exc
