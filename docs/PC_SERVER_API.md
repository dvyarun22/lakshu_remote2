# THAANVI Album Studio — PC Server API Contract

This document defines the HTTP API contract consumed by **THAANVI Mobile Studio Pro** (`com.lakshu.remote`, Flutter).

> **Note**: Your Windows Python **THAANVI Album Studio** repository is not attached to this GitHub repository. This mobile app connects to the real endpoints below with **no fake success responses**, and preserves backward compatibility with your existing legacy `GET /ping` and `POST /cmd` endpoints.

---

## Authentication

Every request from the mobile app includes:

```http
X-Token: <configured-pin-or-pairing-token>
```

- Tokens are stored securely on Android using `EncryptedSharedPreferences` (Android Keystore).
- Tokens are **never** sent in URL query parameters.
- Return `HTTP 401` (or `403`) on missing/invalid tokens.

## Recommended Network

- **Tailscale** private network (preferred): `http://100.x.x.x:8765`
- **LAN** fallback: `http://192.168.x.x:8765`
- Replace `100.x.x.x` with your PC's real Tailscale IP from `tailscale ip -4`.

---

## Legacy Endpoints (Preserved)

| Method | Path | Body / Headers | Purpose |
| :--- | :--- | :--- | :--- |
| `GET` | `/ping` | Header: `X-Token` | Used automatically as fallback when `GET /api/status` returns `404` |
| `POST` | `/cmd` | `{"command": "...", "text": "..."}` | Preserved for `auto_psd`, `place`, `build_all`, `save`, `undo`, `one_click` |

---

## Studio Pro Endpoints

### 1. `GET /api/status`
Returns PC status, Photoshop state, active project, and job queue summary.

```json
{
  "pc_name": "THAANVI-PC",
  "version": "2.0.0",
  "photoshop_running": true,
  "active_document": "Sheet_08.psd",
  "project": {
    "id": "proj_001",
    "name": "Wedding_Arun_Priya",
    "album_size": "12x36",
    "event_type": "Wedding",
    "current_sheet": 8,
    "total_sheets": 30,
    "traditional_count": 140,
    "candid_count": 95,
    "psd_template": "08_12x36_classic.psd",
    "output_folder": "D:\\Albums\\Arun_Priya\\Output",
    "active": true
  },
  "jobs": {
    "current": { "job_id": "j1", "name": "Build Sheet 8", "status": "running", "current_sheet": "8", "progress": 60, "message": "Placing masks..." },
    "pending": [],
    "completed": [],
    "failed": []
  }
}
```

### 2. `GET /api/projects`
```json
{
  "projects": [
    { "id": "proj_001", "name": "Wedding_Arun_Priya", "album_size": "12x36", "event_type": "Wedding", "current_sheet": 8, "total_sheets": 30, "traditional_count": 140, "candid_count": 95, "psd_template": "08.psd", "output_folder": "...", "active": true }
  ]
}
```

### 3. `GET /api/photos?folder=&category=&search=`
`category`: `traditional` | `candid` (omitted when `all`).
`search`: ending numbers or text (e.g. `7878, 7883, 7890`).

```json
{
  "folders": ["Wedding_Trad", "Wedding_Candid"],
  "photos": [
    {
      "id": "p_7878",
      "filename": "DSC_7878.JPG",
      "path": "Wedding_Trad/DSC_7878.JPG",
      "category": "traditional",
      "ending_number": "7878",
      "folder": "Wedding_Trad",
      "thumbnail_url": "/api/thumb?path=Wedding_Trad%2FDSC_7878.JPG"
    }
  ]
}
```
> Thumbnails are loaded with the `X-Token` HTTP header (never query-param tokens).

### 4. `GET /api/psd?folder=`
```json
{
  "folders": ["12x36", "12x30"],
  "psds": [
    {
      "id": "psd_08",
      "filename": "08_12x36.psd",
      "path": "12x36/08_12x36.psd",
      "album_size": "12x36",
      "frame_count": 5,
      "folder": "12x36",
      "thumbnail_url": "/api/psd-thumb?path=12x36%2F08_12x36.psd"
    }
  ]
}
```

### 5. `GET /screen?quality=65&width=1280`
- Returns raw JPEG image bytes (`Content-Type: image/jpeg`).
- Optional response headers for exact pixel mapping:
  - `X-Screen-Width: 1920`
  - `X-Screen-Height: 1080`

### 6. `POST /touch`
Examples sent by the mobile Live PC Screen:
- Tap / Double tap / Right click:
  `{"type": "tap" | "double_tap" | "right_click", "x": 0.5, "y": 0.5, "px": 960, "py": 540, "button": "left" | "right"}`
- Drag:
  `{"type": "drag", "from": {"x": 0.2, "y": 0.3}, "to": {"x": 0.6, "y": 0.7}, "x": 0.6, "y": 0.7}`
- Scroll:
  `{"type": "scroll", "dy": 120, "x": 0.5, "y": 0.5}`
- Hotkey:
  `{"type": "hotkey", "keys": ["ctrl", "z"]}` (`ctrl+s`, `f7`)

### 7. `POST /voice`
Request:
```json
{ "text": "8வது PSD Photoshop la open pannu", "locale": "ta_IN" }
```
Response:
```json
{
  "ok": true,
  "status": "ok",
  "reply_tamil": "8வது PSD Photoshop-இல் திறக்கப்படுகிறது.",
  "action": "open_psd",
  "job_id": "j42",
  "requires_confirmation": false
}
```
For confirmation prompts, set `"requires_confirmation": true` and `"confirm_id": "..."`.

### 8. `POST /confirm`
```json
{ "confirm_id": "...", "approved": true }
```

### 9. `POST /action`
Dispatched actions:
- Preserved: `auto_psd`, `place`, `build_all`, `save`, `undo`, `one_click`
- Studio Pro: `select_project`, `next_sheet`, `prev_sheet`, `open_photoshop`, `show_layers`, `open_psd`, `select_masks` (`exclude_non_frame_layers: true`), `place_photos` (`photos: [...]`, `ending_numbers: [...]`, optional `psd`), `save_psd`, `export_jpg`, `cancel_job`, `retry_job`

### 10. `POST /job` & `GET /job/{job_id}`
- `POST /job`: `{"action": "...", ...}` → returns `{"job": { ... }}`
- `GET /job/{job_id}` → returns single job object
- **Important**: Run only one Photoshop editing operation at a time on the PC worker thread.

### 11. `POST /emergency-stop`
Request: `{"reason": "mobile_emergency_stop"}`
Should immediately signal running Photoshop/Python automation to stop and cancel pending jobs.

---

## Building & Deploying the Android APK

Because this app is a **Flutter Android APK** (`com.lakshu.remote`), pushing source code to GitHub does **not** auto-update the APK already installed on your phone.

1. GitHub Actions workflow (`.github/workflows/main.yml`) builds `app-release.apk` automatically when merged/pushed to `main` (or triggered via `workflow_dispatch`).
2. Download the **`lakshu-remote-apk`** artifact from the Actions run.
3. Transfer `app-release.apk` to your Android phone and install it over the existing **Lakshu/Thaanvi Studio** app (or uninstall first only if the signing key differs from your prior build).
