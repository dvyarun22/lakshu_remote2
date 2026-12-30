# Multi-Project Permanent 3D Flipbook Setup

## Why Previous Projects Were Overwriting Each Other
Previously, the Windows PC Client Portal derived the cloud folder slug **only from the album title** (e.g. `"Puberty"` / `"puberty"` → always `albums/puberty/`).
Every time a new customer project was created with the same name:
- `albums/puberty/index.html` was overwritten (new PIN hash + new sheet list).
- `albums/puberty/sheets/001.jpg ...` were overwritten (previous customer's link showed the new customer's photos!).
- Both projects shared `SESSION_KEY = "thaanvi_cloud_ok_puberty"`.

## What Is Fixed in This Repo
1. **Separated both colliding albums** (zero data loss!):
   - `albums/puberty-32s/` — recovered 32-sheet album + covers from commit `f1d70ce`
   - `albums/puberty-18s/` — 18-sheet album from commit `1d9a036`
   - `albums/puberty/` — legacy folder left intact with per-project stop gate
2. **Central registry:** `albums/projects.json` tracks every project separately (`project_id`, `slug`, `title`, `pin_hash`, `active`, `cloud_url`, `normal_url`).
3. **Per-project Stop/Open gate:** Every flipbook checks `../projects.json?t=<timestamp>` (`cache: "no-store"`). Stopping one project immediately shows **`LINK STOPPED • லிங்க் நிறுத்தப்பட்டுள்ளது`** for **only that customer**.
4. **One-click control from phone or PC (even when PC is OFF):**
   - GitHub → `lakshu_remote2` → **Actions → `Manage 3D Flipbook Project` → Run workflow**
   - Pick `slug` + `action` (`stop` / `open` / `delete_sheets`).
5. **Drop-in PC module:** `docs/client_portal_publisher.py`
   - Call `FlipbookProjectManager.create_new_project(title, sheet_count=24)` whenever clicking **New Project** in the Windows PC Client Portal.
   - Always generates a unique slug like `puberty-20261230-a7f3` + unique PIN.
   - **Never** overwrites an existing project with a different `project_id`.
   - Saves both:
     - **Cloud URL (24/7 even when PC is shut down):** `https://dvyarun22.github.io/lakshu_remote2/albums/<slug>/`
     - **Normal Link (LAN / Tailscale local server):** `http://<ip>:8765/flipbook/<slug>/`
6. **Local Normal Link routes in `docs/remote_server.py`:**
   - `GET /flipbook/projects.json`
   - `GET /flipbook/<slug>/`
   - `GET /flipbook/<slug>/sheets/<file>`
   - `GET /api/flipbooks` (requires `X-Token`)
   - `POST /action` with `{"action": "stop_flipbook" | "open_flipbook", "slug": "..."}` (requires `X-Token`)
