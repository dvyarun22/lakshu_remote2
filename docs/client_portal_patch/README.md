# Patched Windows PC `client_portal` Files (Multi-Project Fix)

Replace these **4 files** inside your Windows PC `client_portal\` folder and restart **THAANVI Album Studio**:
1. `storage.py`
2. `ui.py`
3. `cloud_publisher.py`
4. `server.py`

*(All other files like `__init__.py`, `tunnel.py`, `watermark.py`, `flipbook_video.py`, `video_studio_ui.py`, `requirements.txt`, and `templates/` stay unchanged.)*

## What Was Fixed
1. **`+ New` Yellow Highlight & Stale Project Bug (`ui.py`):**
   - Clears both `_editing_slug` AND `_selected_slug` immediately (no more yellow selection stuck on `puberty`).
   - Clears `Output Sheets Dir` (no longer copies previous project's folder) and resets preview/stats.
   - Always saves the new form first before generating links or calling `Publish Permanent Link (24/7)`.
   - Auto-generates a guaranteed-unique `URL Slug` (e.g., `puberty-20261230-a7f3`) when typing an existing title/name.
   - Added **`+ Save As New`** button right next to `Save Project`.
   - Added smart warning if you change `Output Folder` on an existing project (`Yes` = save as separate NEW project).
2. **Silent Overwrite Bug (`storage.py`):**
   - Creating a new project with an existing slug (case-insensitive) now auto-deduplicates and NEVER inherits the old project's `cloud_url`, `comments`, `approved`, or `pin`.
   - Added immutable `project_id` and per-project `local_closed` stop/open toggle.
3. **Cloud Overwrite Guard & 24/7 Registry Sync (`cloud_publisher.py`):**
   - Refuses to overwrite an existing `albums/<slug>/index.html` on GitHub when publishing a brand-new project.
   - Updates `albums/projects.json` on both Publish (`active: true`) and Close (`active: false`).
   - Injects the per-project stop gate into generated cloud flipbook HTML (compatible with GitHub Actions `Manage 3D Flipbook Project`).
4. **Local Link Cookie Isolation & Per-Project Stop (`server.py`):**
   - Uses a SHA-1-suffixed session cookie per project slug.
   - Returns HTTP `403` (branded closed notice / JSON error) only for the stopped project while all other projects stay live.
