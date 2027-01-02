"""Remote Action Dispatcher, Screen Streamer, Touch Controller, Photoshop Bridge
& Persistent Sequential Job Queue for THAANVI Mobile Command Center."""

from __future__ import annotations

import ctypes
import hashlib
import io
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable

from PIL import Image, ImageOps

from remote_config import (
    atomic_write_json,
    get_permitted_roots,
    is_path_permitted,
    load_remote_config,
)
from remote_logger import RemoteLogger
from remote_security import ALLOWED_HOTKEYS, normalize_hotkey

IMAGE_EXTS = {".jpg", ".jpeg", ".png", ".tif", ".tiff", ".webp"}
SUPPORTED_TOUCH_OPS = {"tap", "double", "right", "drag", "scroll", "hotkey"}

# Optional libraries (clean fallbacks exist when missing)
try:
    import mss as _mss  # type: ignore
except Exception:
    _mss = None

try:
    import pyautogui as _pyautogui  # type: ignore
    _pyautogui.FAILSAFE = False
except Exception:
    _pyautogui = None

try:
    import psutil as _psutil  # type: ignore
except Exception:
    _psutil = None

try:
    import win32com.client as _win32com  # type: ignore
except Exception:
    _win32com = None


def natural_sort_key(text: str) -> list[Any]:
    return [int(tok) if tok.isdigit() else tok.lower() for tok in re.split(r"(\d+)", str(text or ""))]


def _default_find_ps_exe() -> str:
    candidates = [
        r"C:\Program Files\Adobe\Adobe Photoshop 2027\Photoshop.exe",
        r"C:\Program Files\Adobe\Adobe Photoshop 2026\Photoshop.exe",
        r"C:\Program Files\Adobe\Adobe Photoshop 2025\Photoshop.exe",
        r"C:\Program Files\Adobe\Adobe Photoshop 2024\Photoshop.exe",
        r"C:\Program Files\Adobe\Adobe Photoshop 2023\Photoshop.exe",
    ]
    for p in candidates:
        if os.path.exists(p):
            return p
    adobe = r"C:\Program Files\Adobe"
    if os.path.isdir(adobe):
        for name in sorted(os.listdir(adobe), reverse=True):
            exe = os.path.join(adobe, name, "Photoshop.exe")
            if os.path.exists(exe):
                return exe
    return "Photoshop.exe"


def is_photoshop_running() -> bool:
    if _psutil is not None:
        try:
            for proc in _psutil.process_iter(["name"]):
                nm = str(proc.info.get("name") or "").lower()
                if nm == "photoshop.exe":
                    return True
            return False
        except Exception:
            pass
    if sys.platform == "win32":
        try:
            out = subprocess.run(
                ["tasklist", "/FI", "IMAGENAME eq Photoshop.exe", "/NH"],
                capture_output=True,
                text=True,
                timeout=3,
                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
            ).stdout or ""
            return "photoshop.exe" in out.lower()
        except Exception:
            return False
    return False


def get_system_metrics(base_dir: str | Path) -> dict[str, Any]:
    cpu_pct: float | None = None
    ram_pct: float | None = None
    ram_used_gb: float | None = None
    ram_total_gb: float | None = None

    if _psutil is not None:
        try:
            cpu_pct = round(float(_psutil.cpu_percent(interval=0.05)), 1)
            vm = _psutil.virtual_memory()
            ram_pct = round(float(vm.percent), 1)
            ram_used_gb = round(vm.used / (1024 ** 3), 2)
            ram_total_gb = round(vm.total / (1024 ** 3), 2)
        except Exception:
            pass
    elif sys.platform == "win32":
        try:
            class _MEMORYSTATUSEX(ctypes.Structure):
                _fields_ = [
                    ("dwLength", ctypes.c_ulong),
                    ("dwMemoryLoad", ctypes.c_ulong),
                    ("ullTotalPhys", ctypes.c_ulonglong),
                    ("ullAvailPhys", ctypes.c_ulonglong),
                    ("ullTotalPageFile", ctypes.c_ulonglong),
                    ("ullAvailPageFile", ctypes.c_ulonglong),
                    ("ullTotalVirtual", ctypes.c_ulonglong),
                    ("ullAvailVirtual", ctypes.c_ulonglong),
                    ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
                ]
            ms = _MEMORYSTATUSEX()
            ms.dwLength = ctypes.sizeof(_MEMORYSTATUSEX)
            if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(ms)):
                ram_pct = float(ms.dwMemoryLoad)
                ram_total_gb = round(ms.ullTotalPhys / (1024 ** 3), 2)
                ram_used_gb = round((ms.ullTotalPhys - ms.ullAvailPhys) / (1024 ** 3), 2)
        except Exception:
            pass

    free_disk_gb: float | None = None
    total_disk_gb: float | None = None
    try:
        du = shutil.disk_usage(str(base_dir))
        free_disk_gb = round(du.free / (1024 ** 3), 1)
        total_disk_gb = round(du.total / (1024 ** 3), 1)
    except OSError:
        pass

    return {
        "cpu_percent": cpu_pct,
        "ram_percent": ram_pct,
        "ram_used_gb": ram_used_gb,
        "ram_total_gb": ram_total_gb,
        "disk_free_gb": free_disk_gb,
        "disk_total_gb": total_disk_gb,
    }


def _primary_screen_size() -> tuple[int, int]:
    if _pyautogui is not None:
        try:
            sz = _pyautogui.size()
            return (max(1, int(sz.width)), max(1, int(sz.height)))
        except Exception:
            pass
    if sys.platform == "win32":
        try:
            u = ctypes.windll.user32
            return (max(1, int(u.GetSystemMetrics(0))), max(1, int(u.GetSystemMetrics(1))))
        except Exception:
            pass
    return (1920, 1080)


def normalized_to_screen(x: float, y: float, screen_w: int, screen_h: int) -> tuple[int, int]:
    """Convert normalized [0.0..1.0] coordinates into clamped primary monitor pixel coords."""
    if not (0.0 <= x <= 1.0 and 0.0 <= y <= 1.0):
        raise ValueError("Coordinates must be between 0.0 and 1.0.")
    sx = max(0, min(screen_w - 1, int(round(x * (screen_w - 1)))))
    sy = max(0, min(screen_h - 1, int(round(y * (screen_h - 1)))))
    return (sx, sy)


class ScreenStreamer:
    """Thread-safe, throttled primary-monitor JPEG screen capturer."""

    def __init__(self, min_interval_ms: int = 150) -> None:
        self.min_interval_s = max(0.05, float(min_interval_ms) / 1000.0)
        self._lock = threading.Lock()
        self._last_ts = 0.0
        self._last_bytes: bytes | None = None
        self._last_meta: tuple[int, int] = (0, 0)

    def capture_jpeg(self, quality: int = 55, width: int = 1280) -> tuple[bytes, int, int]:
        q = max(15, min(90, int(quality)))
        target_w = max(320, min(1920, int(width)))
        now = time.monotonic()
        with self._lock:
            if self._last_bytes is not None and (now - self._last_ts) < self.min_interval_s:
                return (self._last_bytes, self._last_meta[0], self._last_meta[1])

            img: Image.Image | None = None
            if _mss is not None:
                try:
                    with _mss.mss() as sct:
                        mon = sct.monitors[1] if len(sct.monitors) > 1 else sct.monitors[0]
                        raw = sct.grab(mon)
                        img = Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")
                except Exception:
                    img = None
            if img is None:
                from PIL import ImageGrab
                img = ImageGrab.grab().convert("RGB")

            if img.width > target_w:
                new_h = max(1, int(round(img.height * (target_w / float(img.width)))))
                img = img.resize((target_w, new_h), Image.Resampling.BILINEAR)

            buf = io.BytesIO()
            img.save(buf, format="JPEG", quality=q, optimize=False)
            data = buf.getvalue()
            self._last_bytes = data
            self._last_meta = (img.width, img.height)
            self._last_ts = time.monotonic()
            return (data, img.width, img.height)


class TouchController:
    """Validated mouse & allowlisted hotkey controller (PyAutoGUI or Windows ctypes fallback)."""

    _VK_MAP = {
        "ctrl": 0x11,
        "shift": 0x10,
        "alt": 0x12,
        "escape": 0x1B,
        "enter": 0x0D,
        "space": 0x20,
        "tab": 0x09,
        "f7": 0x76,
        "equal": 0xBB,
        "plus": 0xBB,
        "minus": 0xBD,
    }

    def __init__(self, drag_duration_s: float = 0.25, emergency_check: Callable[[], bool] | None = None) -> None:
        self.drag_duration_s = max(0.05, min(2.0, float(drag_duration_s)))
        self._emergency_check = emergency_check

    def execute(self, payload: dict[str, Any]) -> dict[str, Any]:
        if self._emergency_check and self._emergency_check():
            return {"status": "blocked", "error": "Emergency stop active. Clear stop state first."}
        if not isinstance(payload, dict):
            raise ValueError("Payload must be a JSON object.")

        op = str(payload.get("op") or payload.get("type") or "").strip().lower()
        op_alias = {"double_tap": "double", "right_click": "right", "click": "tap"}
        op = op_alias.get(op, op)
        if op not in SUPPORTED_TOUCH_OPS:
            raise ValueError(f"Unsupported touch operation: {op!r}")

        sw, sh = _primary_screen_size()

        if op == "hotkey":
            keys = normalize_hotkey(payload.get("keys"))
            if keys is None:
                raise ValueError("Hotkey is not in the permitted allowlist.")
            self._send_hotkey(keys)
            return {"status": "ok", "op": "hotkey", "keys": list(keys), "label": ALLOWED_HOTKEYS[keys]}

        if op == "scroll":
            dy = payload.get("dy", 0)
            if not isinstance(dy, (int, float)):
                raise ValueError("scroll dy must be numeric.")
            dy_clamped = max(-20, min(20, int(round(dy))))
            self._scroll(dy_clamped)
            return {"status": "ok", "op": "scroll", "dy": dy_clamped}

        from_obj = payload.get("from") if isinstance(payload.get("from"), dict) else None
        x = payload.get("x") if op != "drag" or from_obj is None else from_obj.get("x")
        y = payload.get("y") if op != "drag" or from_obj is None else from_obj.get("y")
        if not isinstance(x, (int, float)) or not isinstance(y, (int, float)):
            raise ValueError("x and y must be numeric normalized coordinates (0.0..1.0).")
        sx, sy = normalized_to_screen(float(x), float(y), sw, sh)

        if op == "tap":
            self._click(sx, sy, button="left", clicks=1)
            return {"status": "ok", "op": "tap", "screen_x": sx, "screen_y": sy}
        if op == "double":
            self._click(sx, sy, button="left", clicks=2)
            return {"status": "ok", "op": "double", "screen_x": sx, "screen_y": sy}
        if op == "right":
            self._click(sx, sy, button="right", clicks=1)
            return {"status": "ok", "op": "right", "screen_x": sx, "screen_y": sy}
        if op == "drag":
            to_obj = payload.get("to") if isinstance(payload.get("to"), dict) else None
            x2 = payload.get("x2") if to_obj is None else to_obj.get("x")
            y2 = payload.get("y2") if to_obj is None else to_obj.get("y")
            if not isinstance(x2, (int, float)) or not isinstance(y2, (int, float)):
                raise ValueError("drag requires numeric x2 and y2 (0.0..1.0).")
            ex, ey = normalized_to_screen(float(x2), float(y2), sw, sh)
            dur = float(payload.get("duration", self.drag_duration_s))
            dur = max(0.05, min(2.0, dur))
            self._drag(sx, sy, ex, ey, dur)
            return {"status": "ok", "op": "drag", "from": [sx, sy], "to": [ex, ey]}

        raise ValueError(f"Unhandled touch operation: {op!r}")

    def _click(self, x: int, y: int, button: str = "left", clicks: int = 1) -> None:
        if _pyautogui is not None:
            _pyautogui.click(x=x, y=y, button=button, clicks=clicks, interval=0.06)
            return
        if sys.platform == "win32":
            u = ctypes.windll.user32
            u.SetCursorPos(x, y)
            down, up = (0x0008, 0x0010) if button == "right" else (0x0002, 0x0004)
            for _ in range(clicks):
                u.mouse_event(down, 0, 0, 0, 0)
                u.mouse_event(up, 0, 0, 0, 0)
                if clicks > 1:
                    time.sleep(0.05)

    def _drag(self, x1: int, y1: int, x2: int, y2: int, duration: float) -> None:
        if _pyautogui is not None:
            _pyautogui.moveTo(x1, y1)
            _pyautogui.dragTo(x2, y2, duration=duration, button="left")
            return
        if sys.platform == "win32":
            u = ctypes.windll.user32
            u.SetCursorPos(x1, y1)
            u.mouse_event(0x0002, 0, 0, 0, 0)
            steps = max(4, int(duration * 30))
            for i in range(1, steps + 1):
                nx = int(x1 + (x2 - x1) * (i / steps))
                ny = int(y1 + (y2 - y1) * (i / steps))
                u.SetCursorPos(nx, ny)
                time.sleep(duration / steps)
            u.mouse_event(0x0004, 0, 0, 0, 0)

    def _scroll(self, dy: int) -> None:
        if _pyautogui is not None:
            _pyautogui.scroll(dy * 120)
            return
        if sys.platform == "win32":
            ctypes.windll.user32.mouse_event(0x0800, 0, 0, dy * 120, 0)

    def _send_hotkey(self, keys: tuple[str, ...]) -> None:
        if _pyautogui is not None:
            mapped = ["=" if k == "equal" else ("+" if k == "plus" else k) for k in keys]
            _pyautogui.hotkey(*mapped)
            return
        if sys.platform == "win32":
            u = ctypes.windll.user32
            vks = []
            for k in keys:
                if k in self._VK_MAP:
                    vks.append(self._VK_MAP[k])
                elif len(k) == 1:
                    vks.append(ord(k.upper()))
            for vk in vks:
                u.keybd_event(vk, 0, 0, 0)
            for vk in reversed(vks):
                u.keybd_event(vk, 0, 2, 0)


class PhotoshopBridge:
    """Serialized bridge to Photoshop COM / ExtendScript JSX dispatcher."""

    def __init__(
        self,
        base_dir: str | Path,
        *,
        ps_exe_finder: Callable[[], str] | None = None,
        timeout_seconds: int = 120,
        logger: RemoteLogger | None = None,
    ) -> None:
        self.base_dir = Path(base_dir)
        self.ps_dir = self.base_dir / "photoshop"
        self.dispatch_jsx = self.ps_dir / "remote_dispatch.jsx"
        self.job_json = self.ps_dir / "remote_ps_job.json"
        self.result_json = self.ps_dir / "remote_ps_result.json"
        self._find_ps_exe = ps_exe_finder or _default_find_ps_exe
        self.timeout_seconds = max(10, int(timeout_seconds))
        self.logger = logger
        self._ps_lock = threading.Lock()  # STRICT: never run 2 PS edits concurrently!

    def launch_photoshop(self) -> dict[str, Any]:
        if is_photoshop_running():
            return {"ok": True, "already_running": True, "message": "Photoshop is already running."}
        exe = self._find_ps_exe()
        if not exe or (exe != "Photoshop.exe" and not os.path.isfile(exe)):
            return {"ok": False, "error": f"Photoshop executable not found: {exe}"}
        try:
            subprocess.Popen([exe], close_fds=True)
            return {"ok": True, "already_running": False, "message": f"Launching {os.path.basename(exe)}"}
        except OSError as exc:
            return {"ok": False, "error": f"Could not launch Photoshop: {exc}"}

    def run_action(self, action: str, params: dict[str, Any] | None = None, timeout_s: int | None = None) -> dict[str, Any]:
        if not self.dispatch_jsx.exists():
            return {"ok": False, "error": f"Missing dispatcher script: {self.dispatch_jsx}"}
        if not self._ps_lock.acquire(timeout=1.0):
            return {"ok": False, "busy": True, "error": "Another Photoshop operation is already running."}
        try:
            job_id = f"rps_{int(time.time() * 1000)}_{secrets.token_hex(3)}"
            payload = dict(params or {})
            payload["job_id"] = job_id
            payload["action"] = str(action)
            self.ps_dir.mkdir(parents=True, exist_ok=True)
            atomic_write_json(self.job_json, payload)

            # Try COM DoJavaScriptFile first when pywin32 is installed & PS running
            launched = False
            if _win32com is not None and is_photoshop_running():
                try:
                    ps_app = _win32com.Dispatch("Photoshop.Application")
                    ps_app.DoJavaScriptFile(str(self.dispatch_jsx))
                    launched = True
                except Exception as exc:
                    if self.logger:
                        self.logger.warning("ps_com_fallback", f"COM failed, falling back to -r: {exc}")

            if not launched:
                exe = self._find_ps_exe()
                if not exe or (exe != "Photoshop.exe" and not os.path.isfile(exe)):
                    return {"ok": False, "error": "Photoshop executable not available."}
                try:
                    subprocess.Popen([exe, "-r", str(self.dispatch_jsx)], close_fds=True)
                except OSError as exc:
                    return {"ok": False, "error": f"Failed to start Photoshop: {exc}"}

            wait_s = int(timeout_s or self.timeout_seconds)
            deadline = time.monotonic() + wait_s
            while time.monotonic() < deadline:
                if self.result_json.exists():
                    try:
                        res = json.loads(self.result_json.read_text(encoding="utf-8"))
                        if isinstance(res, dict) and str(res.get("job_id") or "") == job_id:
                            return res
                    except Exception:
                        pass
                time.sleep(0.35)
            return {"ok": False, "timeout": True, "error": f"Photoshop did not respond within {wait_s}s."}
        finally:
            self._ps_lock.release()


class RemoteJobQueue:
    """Persistent sequential background job queue (strictly 1 PS job at a time)."""

    def __init__(
        self,
        base_dir: str | Path,
        executor: Callable[[dict[str, Any]], dict[str, Any]],
        logger: RemoteLogger | None = None,
    ) -> None:
        self.base_dir = Path(base_dir)
        self.state_path = self.base_dir / "logs" / "remote_job_queue.json"
        self._executor = executor
        self.logger = logger
        self._lock = threading.Lock()
        self._jobs: list[dict[str, Any]] = []
        self._active_job_id = ""
        self._worker_running = False
        self._stopped = False
        self._load_state()

    def _load_state(self) -> None:
        if not self.state_path.exists():
            return
        try:
            raw = json.loads(self.state_path.read_text(encoding="utf-8"))
            if isinstance(raw, list):
                for j in raw:
                    if isinstance(j, dict):
                        # Recover interrupted jobs cleanly on startup
                        if j.get("status") == "running":
                            j["status"] = "failed"
                            j["error"] = "Interrupted by restart; retry safely after checking Photoshop."
                        self._jobs.append(j)
        except Exception:
            self._jobs = []

    def _persist_locked(self) -> None:
        try:
            atomic_write_json(self.state_path, self._jobs[-100:])
        except OSError:
            pass

    @staticmethod
    def _signature(action: str, params: dict[str, Any]) -> str:
        blob = json.dumps({"action": action, "params": params}, sort_keys=True, ensure_ascii=False)
        return hashlib.sha1(blob.encode("utf-8")).hexdigest()[:16]

    def enqueue(self, action: str, params: dict[str, Any] | None = None) -> tuple[dict[str, Any], bool]:
        """Enqueue a job; prevents duplicate pending/running jobs with identical action+params."""
        p = dict(params or {})
        sig = self._signature(action, p)
        with self._lock:
            if self._stopped:
                return ({"status": "blocked", "error": "Emergency stop is active. Reset before queuing new jobs."}, False)
            for existing in self._jobs:
                if existing.get("sig") == sig and existing.get("status") in ("pending", "running"):
                    return (dict(existing), False)
            job = {
                "job_id": f"job_{int(time.time() * 1000)}_{secrets.token_hex(3)}",
                "action": str(action),
                "params": p,
                "sig": sig,
                "status": "pending",
                "progress": 0,
                "message": "Queued",
                "error": "",
                "result": None,
                "created_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
                "updated_at": time.strftime("%Y-%m-%dT%H:%M:%S"),
            }
            self._jobs.append(job)
            self._persist_locked()
            self._ensure_worker_locked()
            return (dict(job), True)

    def _ensure_worker_locked(self) -> None:
        if self._worker_running:
            return
        self._worker_running = True
        threading.Thread(target=self._worker_loop, name="RemoteJobQueueWorker", daemon=True).start()

    def _worker_loop(self) -> None:
        while True:
            with self._lock:
                if self._stopped:
                    self._worker_running = False
                    self._active_job_id = ""
                    return
                nxt = next((j for j in self._jobs if j.get("status") == "pending"), None)
                if nxt is None:
                    self._worker_running = False
                    self._active_job_id = ""
                    return
                nxt["status"] = "running"
                nxt["progress"] = 15
                nxt["message"] = f"Running {nxt['action']}..."
                nxt["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                self._active_job_id = nxt["job_id"]
                self._persist_locked()
                snapshot = dict(nxt)

            try:
                res = self._executor(snapshot)
                ok = bool(isinstance(res, dict) and res.get("status") == "ok")
                with self._lock:
                    target = self._find_locked(snapshot["job_id"])
                    if target is not None:
                        if target.get("status") == "cancelled":
                            pass
                        elif ok:
                            target["status"] = "completed"
                            target["progress"] = 100
                            target["message"] = str(res.get("message") or "Completed")
                            target["result"] = res
                        else:
                            target["status"] = "failed"
                            target["progress"] = 100
                            target["error"] = str(res.get("error") or res.get("message") or "Job failed")
                            target["result"] = res
                        target["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                        self._persist_locked()
            except Exception as exc:
                with self._lock:
                    target = self._find_locked(snapshot["job_id"])
                    if target is not None:
                        target["status"] = "failed"
                        target["error"] = str(exc)
                        target["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                        self._persist_locked()

    def _find_locked(self, job_id: str) -> dict[str, Any] | None:
        for j in self._jobs:
            if j.get("job_id") == job_id:
                return j
        return None

    def get(self, job_id: str) -> dict[str, Any] | None:
        with self._lock:
            j = self._find_locked(job_id)
            return dict(j) if j is not None else None

    def list_jobs(self, limit: int = 50) -> list[dict[str, Any]]:
        with self._lock:
            return [dict(j) for j in self._jobs[-max(1, min(200, limit)):]][::-1]

    def cancel(self, job_id: str) -> tuple[bool, str]:
        with self._lock:
            j = self._find_locked(job_id)
            if j is None:
                return (False, "Job not found.")
            if j["status"] == "pending":
                j["status"] = "cancelled"
                j["message"] = "Cancelled before start."
                j["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                self._persist_locked()
                return (True, "Pending job cancelled.")
            if j["status"] == "running":
                # Write cancel flag for safe-to-interrupt JSX loops without corrupting disk writes!
                cancel_flag = self.base_dir / ".preview_cache" / "cancel_job.flag"
                cancel_flag.parent.mkdir(parents=True, exist_ok=True)
                cancel_flag.write_text("cancel", encoding="utf-8")
                j["status"] = "cancelled"
                j["message"] = "Cancellation signalled safely."
                j["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                self._persist_locked()
                return (True, "Running job signalled to stop safely.")
            return (False, f"Job is already {j['status']}.")

    def retry(self, job_id: str) -> tuple[bool, dict[str, Any] | None, str]:
        with self._lock:
            if self._stopped:
                return (False, None, "Emergency stop is active.")
            j = self._find_locked(job_id)
            if j is None:
                return (False, None, "Job not found.")
            if j["status"] not in ("failed", "cancelled"):
                return (False, None, f"Only failed/cancelled jobs can be retried (status={j['status']}).")
            j["status"] = "pending"
            j["progress"] = 0
            j["error"] = ""
            j["message"] = "Re-queued for retry"
            j["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
            self._persist_locked()
            self._ensure_worker_locked()
            return (True, dict(j), "Job re-queued.")

    def emergency_stop(self) -> dict[str, Any]:
        cancelled = 0
        with self._lock:
            self._stopped = True
            for j in self._jobs:
                if j["status"] == "pending":
                    j["status"] = "cancelled"
                    j["message"] = "Cancelled by Emergency Stop."
                    j["updated_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                    cancelled += 1
            active_id = self._active_job_id
            self._persist_locked()
        try:
            cancel_flag = self.base_dir / ".preview_cache" / "cancel_job.flag"
            cancel_flag.parent.mkdir(parents=True, exist_ok=True)
            cancel_flag.write_text("cancel", encoding="utf-8")
        except OSError:
            pass
        return {"cancelled_pending": cancelled, "active_job_id": active_id, "stopped": True}

    def clear_emergency_stop(self) -> None:
        with self._lock:
            self._stopped = False

    def is_stopped(self) -> bool:
        with self._lock:
            return self._stopped

    def current_job(self) -> dict[str, Any] | None:
        with self._lock:
            if not self._active_job_id:
                return None
            j = self._find_locked(self._active_job_id)
            return dict(j) if j else None


class RemoteActionEngine:
    """Central allowlisted action engine connecting Mobile UI + Voice to Desktop Studio & Photoshop."""

    ALLOWED_STUDIO_ACTIONS = frozenset({
        "auto_psd",
        "place_in_ps",
        "place",
        "build_all",
        "save_psd_jpg",
        "save",
        "undo",
        "one_click_album",
        "one_click",
        "delete_selected",
        "delete",
        "stop",
        "next_sheet",
        "prev_sheet",
        "update_psd_text",
        "open_project",
        "approve_sheet",
        "reject_sheet",
        "rebuild_sheet",
        "set_photo_folder",
        "open_photoshop",
        "show_layers",
        "select_masks",
        "subject_cutout",
        "open_psd",
        "place_photos",
        "open_folder",
        "clear_emergency_stop",
        "open_oa_bar",
        "oa_open_photos",
        "oa_apply_photos",
        "oa_swap_photos",
        "oa_quote_text",
        "oa_name_text",
        "oa_random_font",
        "open_design_library",
        "open_one_click_queue",
        "open_manual_auto",
        "move_to_finishing",
        "restore_from_finishing",
    })

    def __init__(
        self,
        app: Any,
        base_dir: str | Path,
        actions_map: dict[str, Callable[[], Any]] | None = None,
        *,
        ps_bridge: PhotoshopBridge | None = None,
        logger: RemoteLogger | None = None,
    ) -> None:
        self.app = app
        self.base_dir = Path(base_dir)
        self.cfg = load_remote_config(base_dir)
        self.logger = logger or RemoteLogger(base_dir)
        self.actions_map = dict(actions_map or {})
        self.ps_bridge = ps_bridge or PhotoshopBridge(
            base_dir,
            timeout_seconds=int(self.cfg.get("ps_script_timeout_seconds", 120)),
            logger=self.logger,
        )
        self.job_queue = RemoteJobQueue(base_dir, self._execute_job, logger=self.logger)
        self.streamer = ScreenStreamer(int(self.cfg.get("screen_min_interval_ms", 150)))
        self.touch = TouchController(
            float(self.cfg.get("drag_duration_seconds", 0.25)),
            emergency_check=self.job_queue.is_stopped,
        )
        self._last_doc_status: dict[str, Any] = {"has_document": False, "document": "", "width_px": 0, "height_px": 0}
        self._emergency_active = False
        self._known_permitted_dirs: set[str] = set()

    def permitted_roots(self) -> list[str]:
        return get_permitted_roots(self.base_dir, app=self.app, cfg=self.cfg)

    @staticmethod
    def _clean_path_str(raw: Any) -> str:
        s = str(raw or "").strip().strip('"').strip("'")
        if not s:
            return ""
        # Handle Windows drive paths arriving with forward slashes from mobile/JSON
        if os.name == "nt":
            s = s.replace("/", "\\")
        return s

    @staticmethod
    def _norm_abs(path: str) -> str:
        try:
            return os.path.normcase(os.path.realpath(os.path.abspath(path)))
        except Exception:
            return os.path.normcase(os.path.normpath(path))

    def _remember_dir(self, path: str) -> None:
        cleaned = self._clean_path_str(path)
        if cleaned and os.path.isdir(cleaned):
            self._known_permitted_dirs.add(cleaned)

    def effective_permitted_roots(self) -> list[str]:
        """Combine remote_config roots with active Studio folders, project folders, and browsed dirs."""
        candidates: list[str] = []
        try:
            candidates.extend(self.permitted_roots() or [])
        except Exception:
            pass

        for sub in ("templates", "Projects", "output", "PSD", "Photos"):
            p = str(self.base_dir / sub)
            if os.path.isdir(p):
                candidates.append(p)

        if self.app is not None:
            for attr in (
                "current_psd_folder",
                "current_folder",
                "current_candid_folder",
                "current_output_folder",
            ):
                val = str(getattr(self.app, attr, "") or "").strip()
                if val:
                    candidates.append(val)

        # Include folders referenced by saved .tproj projects inside base_dir/Projects
        pdir = self.base_dir / "Projects"
        if pdir.is_dir():
            for fp in pdir.glob("*.tproj"):
                try:
                    data = json.loads(fp.read_text(encoding="utf-8"))
                    if isinstance(data, dict):
                        for key in ("output_folder", "psd_folder", "photo_folder", "trad_folder", "candid_folder"):
                            v = str(data.get(key) or "").strip()
                            if v:
                                candidates.append(v)
                except Exception:
                    continue

        candidates.extend(sorted(self._known_permitted_dirs))

        seen: set[str] = set()
        out: list[str] = []
        for raw in candidates:
            c = self._clean_path_str(raw)
            if not c:
                continue
            nk = self._norm_abs(c)
            if nk not in seen:
                seen.add(nk)
                out.append(c)
        return out

    def _is_within_roots(self, path: str, roots: list[str] | None = None) -> bool:
        cleaned = self._clean_path_str(path)
        if not cleaned:
            return False
        active_roots = roots if roots is not None else self.effective_permitted_roots()
        try:
            if is_path_permitted(cleaned, active_roots):
                return True
        except Exception:
            pass
        target_norm = self._norm_abs(cleaned)
        for r in active_roots:
            rc = self._clean_path_str(r)
            if not rc:
                continue
            root_norm = self._norm_abs(rc)
            try:
                if os.path.commonpath([target_norm, root_norm]) == root_norm:
                    return True
            except ValueError:
                # Different Windows drives raise ValueError — continue checking other roots
                continue
        return False

    def _resolve_permitted_file(
        self,
        raw_path: str,
        *,
        search_dirs: list[str] | None = None,
        exts: set[str] | None = None,
        roots: list[str] | None = None,
    ) -> tuple[str, str]:
        """Resolve an absolute or relative/bare studio filename safely inside permitted roots.
        Returns (resolved_path, error_message).
        """
        cleaned = self._clean_path_str(raw_path)
        if not cleaned:
            return ("", "File path is empty.")

        eff_roots = roots if roots is not None else self.effective_permitted_roots()
        candidate_dirs: list[str] = []
        for d in (search_dirs or []):
            dc = self._clean_path_str(d)
            if dc and os.path.isdir(dc):
                candidate_dirs.append(dc)
        for r in eff_roots:
            if os.path.isdir(r) and r not in candidate_dirs:
                candidate_dirs.append(r)

        resolved = ""
        if os.path.isabs(cleaned) or os.path.isfile(cleaned):
            resolved = os.path.abspath(cleaned)
        else:
            # Relative path or bare filename (e.g. "002.psd" or "12x36/002.psd")
            for base in candidate_dirs:
                trial = os.path.join(base, cleaned)
                if os.path.isfile(trial):
                    resolved = os.path.abspath(trial)
                    break
            # Fallback: search by exact basename inside explicit search_dirs only
            if not resolved and os.sep not in cleaned and "/" not in cleaned:
                target_low = cleaned.lower()
                for base in (search_dirs or []):
                    bc = self._clean_path_str(base)
                    if not bc or not os.path.isdir(bc):
                        continue
                    for dp, dns, fns in os.walk(bc):
                        dns[:] = [d for d in dns if d.lower() not in {".preview_cache", "__pycache__", ".git"}]
                        for fn in fns:
                            if fn.lower() == target_low:
                                resolved = os.path.abspath(os.path.join(dp, fn))
                                break
                        if resolved:
                            break
                    if resolved:
                        break

        if not resolved:
            return ("", f"File not found on PC: {cleaned}")
        if exts and os.path.splitext(resolved)[1].lower() not in exts:
            return ("", f"Unsupported file type: {os.path.basename(resolved)}")
        if not os.path.isfile(resolved):
            return ("", f"File missing on PC: {resolved}")
        if not self._is_within_roots(resolved, eff_roots):
            return ("", f"Path is outside permitted studio folders: {resolved} (add its parent folder in PC remote_config or open it in Studio).")
        return (resolved, "")

    @staticmethod
    def _find_or_create_finishing_dir(parent_dir: str) -> str:
        """Reuse an existing Finishing/Finished subfolder inside parent_dir, or create Finishing."""
        try:
            for entry in os.listdir(parent_dir):
                low = entry.lower()
                if low in ("finishing", "finished"):
                    cand = os.path.join(parent_dir, entry)
                    if os.path.isdir(cand):
                        return cand
        except OSError:
            pass
        fin_dir = os.path.join(parent_dir, "Finishing")
        os.makedirs(fin_dir, exist_ok=True)
        return fin_dir

    def _move_files_to_finishing(self, file_paths: list[str]) -> dict[str, Any]:
        """Move each used photo into a 'Finishing' subfolder inside its OWN source folder.
        Works for individual, group, traditional, candid, or any nested photo folder.
        Never nests Finishing/Finishing and handles filename collisions safely.
        """
        moved: list[dict[str, str]] = []
        moved_paths: list[str] = []
        moved_map: dict[str, str] = {}
        finishing_folders: list[str] = []
        skipped: list[str] = []
        errors: list[str] = []
        seen_folders: set[str] = set()

        for raw in file_paths:
            fp = self._clean_path_str(raw)
            if not fp or not os.path.isfile(fp):
                skipped.append(f"Missing: {os.path.basename(fp) if fp else raw}")
                continue
            ext = os.path.splitext(fp)[1].lower()
            if ext not in IMAGE_EXTS:
                skipped.append(f"Skipped non-image: {os.path.basename(fp)}")
                continue
            parent_dir = os.path.dirname(fp)
            if not parent_dir or not os.path.isdir(parent_dir):
                skipped.append(f"No parent dir: {os.path.basename(fp)}")
                continue
            if os.path.basename(parent_dir).lower() in ("finishing", "finished"):
                skipped.append(f"Already in Finishing: {os.path.basename(fp)}")
                continue

            try:
                fin_dir = self._find_or_create_finishing_dir(parent_dir)
                base_name = os.path.basename(fp)
                stem, orig_ext = os.path.splitext(base_name)
                dest = os.path.join(fin_dir, base_name)
                counter = 1
                while os.path.exists(dest) and counter < 1000:
                    dest = os.path.join(fin_dir, f"{stem}_{counter}{orig_ext}")
                    counter += 1

                try:
                    shutil.move(fp, dest)
                except OSError:
                    # Windows lock-safe fallback: copy -> verify size -> remove source
                    shutil.copy2(fp, dest)
                    if os.path.isfile(dest) and os.path.getsize(dest) == os.path.getsize(fp):
                        os.remove(fp)
                    else:
                        raise

                self._remember_dir(fin_dir)
                moved.append({"src": fp, "dest": dest, "folder": fin_dir})
                moved_paths.append(fp)
                moved_map[fp] = dest
                fnk = self._norm_abs(fin_dir)
                if fnk not in seen_folders:
                    seen_folders.add(fnk)
                    finishing_folders.append(fin_dir)
            except Exception as exc:
                errors.append(f"{os.path.basename(fp)}: {exc}")

        # Sync desktop Tkinter app lists & grids so moved photos vanish from active grids immediately
        if moved_paths and self.app is not None:
            moved_norm = {os.path.normcase(os.path.normpath(x)) for x in moved_paths}
            dest_norm = {os.path.normcase(os.path.normpath(v)) for v in moved_map.values()}

            def _sync_app_after_move() -> None:
                used = getattr(self.app, "used_photos", None)
                if isinstance(used, set):
                    used.update(moved_norm)
                    used.update(dest_norm)
                for attr in ("trad_all_paths", "candid_all_paths"):
                    lst = getattr(self.app, attr, None)
                    if isinstance(lst, list):
                        filtered = [
                            item for item in lst
                            if os.path.normcase(os.path.normpath(str(item))) not in moved_norm
                        ]
                        setattr(self.app, attr, filtered)
                if hasattr(self.app, "_rebuild_split_grids"):
                    try:
                        self.app._rebuild_split_grids()
                    except Exception:
                        pass
                if hasattr(self.app, "_autosave_now"):
                    try:
                        self.app._autosave_now()
                    except Exception:
                        pass

            self._run_on_tk(_sync_app_after_move, wait_s=1.5)

        return {
            "moved": moved,
            "moved_paths": moved_paths,
            "moved_map": moved_map,
            "moved_count": len(moved_paths),
            "finishing_folders": finishing_folders,
            "skipped": skipped,
            "errors": errors,
        }

    def _restore_files_from_finishing(self, file_paths: list[str]) -> dict[str, Any]:
        """Restore photo(s) from a Finishing/Finished subfolder back to their parent folder."""
        restored: list[dict[str, str]] = []
        errors: list[str] = []
        roots = self.effective_permitted_roots()

        for raw in file_paths:
            resolved, rerr = self._resolve_permitted_file(raw, exts=IMAGE_EXTS, roots=roots)
            if not resolved:
                errors.append(rerr or str(raw))
                continue
            cur_dir = os.path.dirname(resolved)
            if os.path.basename(cur_dir).lower() not in ("finishing", "finished"):
                continue
            parent_dir = os.path.dirname(cur_dir)
            if not parent_dir or not os.path.isdir(parent_dir):
                errors.append(f"Parent folder missing for {os.path.basename(resolved)}")
                continue
            try:
                base_name = os.path.basename(resolved)
                stem, orig_ext = os.path.splitext(base_name)
                dest = os.path.join(parent_dir, base_name)
                counter = 1
                while os.path.exists(dest) and counter < 1000:
                    dest = os.path.join(parent_dir, f"{stem}_{counter}{orig_ext}")
                    counter += 1
                shutil.move(resolved, dest)
                restored.append({"src": resolved, "dest": dest})
            except Exception as exc:
                errors.append(f"{os.path.basename(resolved)}: {exc}")

        if restored and self.app is not None:
            def _sync_restore() -> None:
                used = getattr(self.app, "used_photos", None)
                if isinstance(used, set):
                    for item in restored:
                        used.discard(os.path.normcase(os.path.normpath(item["src"])))
                        used.discard(os.path.normcase(os.path.normpath(item["dest"])))
                if hasattr(self.app, "_rebuild_split_grids"):
                    try:
                        self.app._rebuild_split_grids()
                    except Exception:
                        pass
                if hasattr(self.app, "_autosave_now"):
                    try:
                        self.app._autosave_now()
                    except Exception:
                        pass

            self._run_on_tk(_sync_restore, wait_s=1.5)

        return {"restored": restored, "restored_count": len(restored), "errors": errors}

    def _run_on_tk(self, fn: Callable[[], Any], wait_s: float = 5.0) -> tuple[bool, Any, str]:
        """Thread-safely execute fn on the Tkinter main thread via app._post(fn)."""
        if self.app is None:
            return (False, None, "Desktop Studio is not attached.")
        done = threading.Event()
        box: dict[str, Any] = {"result": None, "error": ""}

        def _wrapped() -> None:
            try:
                box["result"] = fn()
            except Exception as exc:
                box["error"] = str(exc)
            finally:
                done.set()

        try:
            if hasattr(self.app, "_post") and callable(self.app._post):
                self.app._post(_wrapped)
            elif hasattr(self.app, "root") and hasattr(self.app.root, "after"):
                self.app.root.after(0, _wrapped)
            else:
                return (False, None, "Tkinter main-thread dispatcher (_post) not available.")
        except Exception as exc:
            return (False, None, str(exc))

        if not done.wait(timeout=wait_s):
            return (True, None, "Dispatched to Studio UI thread.")
        if box["error"]:
            return (False, None, box["error"])
        return (True, box["result"], "ok")

    def _execute_job(self, job: dict[str, Any]) -> dict[str, Any]:
        return self.execute_action(str(job.get("action") or ""), dict(job.get("params") or {}))

    def execute_action(self, action_name: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        act = str(action_name or "").strip().lower()
        p = dict(params or {})

        if act == "clear_emergency_stop":
            self._emergency_active = False
            self.job_queue.clear_emergency_stop()
            return {"status": "ok", "action": act, "message": "Emergency stop cleared."}

        if self._emergency_active and act not in ("stop", "clear_emergency_stop"):
            return {"status": "blocked", "action": act, "error": "Emergency stop is active. Reset first."}

        if act not in self.ALLOWED_STUDIO_ACTIONS:
            return {"status": "error", "action": act, "error": f"Action not allowed: {act}"}

        # Alias normalization
        alias_map = {
            "place_in_ps": "place",
            "save_psd_jpg": "save",
            "one_click_album": "one_click",
            "delete_selected": "delete",
        }
        mapped = alias_map.get(act, act)

        # Actions wired to existing desktop app._post(fn) callbacks
        if mapped in self.actions_map:
            ok, _res, err = self._run_on_tk(self.actions_map[mapped])
            if not ok:
                return {"status": "error", "action": act, "error": err}
            return {"status": "ok", "action": act, "message": f"{act} dispatched successfully."}

        # Additional desktop studio controls
        if act == "update_psd_text":
            if self.app is not None and hasattr(self.app, "replace_psd_text_now"):
                ok, _r, err = self._run_on_tk(self.app.replace_psd_text_now)
                return {"status": "ok" if ok else "error", "action": act, "message": "PSD text update triggered." if ok else "", "error": "" if ok else err}
            return {"status": "error", "action": act, "error": "Desktop Studio not available."}

        if act == "next_sheet":
            def _next() -> str:
                self.app._active_sheet_num = int(getattr(self.app, "_active_sheet_num", 1)) + 1
                if hasattr(self.app, "_update_sheet_label"):
                    self.app._update_sheet_label()
                if hasattr(self.app, "_rebuild_sheet_strip"):
                    self.app._rebuild_sheet_strip()
                return f"{self.app._active_sheet_num:03d}"
            ok, snum, err = self._run_on_tk(_next)
            return {"status": "ok" if ok else "error", "action": act, "sheet": snum, "message": f"Sheet {snum}" if ok else "", "error": "" if ok else err}

        if act == "prev_sheet":
            def _prev() -> str:
                self.app._active_sheet_num = max(1, int(getattr(self.app, "_active_sheet_num", 1)) - 1)
                if hasattr(self.app, "_update_sheet_label"):
                    self.app._update_sheet_label()
                if hasattr(self.app, "_rebuild_sheet_strip"):
                    self.app._rebuild_sheet_strip()
                return f"{self.app._active_sheet_num:03d}"
            ok, snum, err = self._run_on_tk(_prev)
            return {"status": "ok" if ok else "error", "action": act, "sheet": snum, "message": f"Sheet {snum}" if ok else "", "error": "" if ok else err}

        if act == "open_project":
            tproj = str(p.get("path") or "").strip()
            resolved_proj, perr = self._resolve_permitted_file(
                tproj,
                search_dirs=[str(self.base_dir / "Projects")],
                exts={".tproj"},
            )
            if not resolved_proj:
                return {"status": "error", "action": act, "error": perr or "Project path not permitted or missing."}
            ok, _r, err = self._run_on_tk(lambda: self.app._load_project_data(resolved_proj))
            return {"status": "ok" if ok else "error", "action": act, "message": f"Opened {os.path.basename(resolved_proj)}" if ok else "", "error": "" if ok else err}

        if act == "set_photo_folder":
            folder = self._clean_path_str(p.get("path") or "")
            kind = str(p.get("kind") or "trad").lower()
            if not self._is_within_roots(folder) or not os.path.isdir(folder):
                return {"status": "error", "action": act, "error": f"Folder not permitted or does not exist: {folder}"}
            self._remember_dir(folder)
            def _set_dir() -> int:
                if kind == "candid":
                    self.app.current_candid_folder = folder
                    self.app.candid_all_paths = self.app._scan_images(folder)
                    cnt = len(self.app.candid_all_paths)
                else:
                    self.app.current_folder = folder
                    self.app.trad_all_paths = self.app._scan_images(folder)
                    cnt = len(self.app.trad_all_paths)
                self.app._rebuild_split_grids()
                self.app._autosave_now()
                return cnt
            ok, cnt, err = self._run_on_tk(_set_dir)
            return {"status": "ok" if ok else "error", "action": act, "count": cnt, "message": f"Loaded {cnt} photo(s)." if ok else "", "error": "" if ok else err}

        if act in ("approve_sheet", "reject_sheet", "rebuild_sheet"):
            decision = "ok" if act == "approve_sheet" else "change"
            note = str(p.get("note") or ("Rebuild requested from mobile" if act == "rebuild_sheet" else ""))
            sheet_name = str(p.get("name") or "")
            return self.submit_sheet_approval(sheet_name, decision, note)

        # Direct Photoshop actions via serialized PhotoshopBridge
        if act == "open_photoshop":
            res = self.ps_bridge.launch_photoshop()
            return {"status": "ok" if res.get("ok") else "error", "action": act, **res}

        if act == "show_layers":
            res = self.ps_bridge.run_action("show_layers")
            return {"status": "ok" if res.get("ok") else "error", "action": act, **res}

        if act == "select_masks":
            cnt = max(1, min(30, int(p.get("count", 1) or 1)))
            strict_mask = bool(p.get("strict_rect_black_mask", True))
            res = self.ps_bridge.run_action("select_masks", {"count": cnt, "strict_rect_black_mask": strict_mask})
            return {"status": "ok" if res.get("ok") else "error", "action": act, **res}

        if act == "subject_cutout":
            res = self.ps_bridge.run_action("subject_cutout")
            return {"status": "ok" if res.get("ok") else "error", "action": act, **res}

        if act == "open_psd":
            raw_psd = str(p.get("psd_path") or p.get("psd") or p.get("path") or p.get("file") or "").strip()
            psd_dirs = [str(self.base_dir / "templates"), str(self.base_dir / "PSD")]
            if self.app is not None and getattr(self.app, "current_psd_folder", ""):
                psd_dirs.insert(0, str(getattr(self.app, "current_psd_folder")))
            psd_path, perr = self._resolve_permitted_file(raw_psd, search_dirs=psd_dirs, exts={".psd", ".psb"})
            if not psd_path:
                self.logger.warning("open_psd_rejected", f"raw={raw_psd} err={perr}")
                return {"status": "error", "action": act, "error": perr or "PSD path not permitted or missing."}
            self._remember_dir(os.path.dirname(psd_path))
            res = self.ps_bridge.run_action("open_psd", {"psd_path": psd_path})
            return {"status": "ok" if res.get("ok") else "error", "action": act, **res}

        if act == "place_photos":
            paths = p.get("photo_paths") or p.get("photos") or p.get("paths") or []
            if not isinstance(paths, list) or not paths:
                return {"status": "error", "action": act, "error": "photo_paths list required."}
            roots = self.effective_permitted_roots()
            photo_dirs: list[str] = []
            if self.app is not None:
                for attr in ("current_folder", "current_candid_folder"):
                    d = str(getattr(self.app, attr, "") or "").strip()
                    if d and os.path.isdir(d):
                        photo_dirs.append(d)
            # Strictly preserve exact caller pick order (1st, 2nd, 3rd, 4th...)
            safe_paths: list[str] = []
            rejected_photos: list[str] = []
            for x in paths:
                if not isinstance(x, str):
                    continue
                rx, rerr = self._resolve_permitted_file(x, search_dirs=photo_dirs, exts=IMAGE_EXTS, roots=roots)
                if rx:
                    safe_paths.append(rx)
                else:
                    rejected_photos.append(rerr or x)
            if not safe_paths:
                detail = "; ".join(rejected_photos[:2])
                return {"status": "error", "action": act, "error": f"No valid permitted photo files found. {detail}".strip()}

            raw_psd = str(p.get("psd_path") or p.get("psd") or p.get("path") or p.get("file") or "").strip()
            psd_path = ""
            if raw_psd:
                psd_dirs = [str(self.base_dir / "templates"), str(self.base_dir / "PSD")]
                if self.app is not None and getattr(self.app, "current_psd_folder", ""):
                    psd_dirs.insert(0, str(getattr(self.app, "current_psd_folder")))
                psd_path, perr = self._resolve_permitted_file(raw_psd, search_dirs=psd_dirs, exts={".psd", ".psb"}, roots=roots)
                if not psd_path:
                    return {"status": "error", "action": act, "error": f"Target PSD error: {perr}"}
                self._remember_dir(os.path.dirname(psd_path))

            exact_psd_only = bool(p.get("exact_psd_only", bool(psd_path)))
            partial_fill = bool(p.get("partial_fill", True))
            allow_fewer = bool(p.get("allow_fewer_photos", True))
            leave_empty = bool(p.get("leave_remaining_empty", True))
            priority_order = bool(p.get("priority_order", True))
            strict_orientation = bool(p.get("strict_orientation", True))
            strict_rect_black_mask = bool(p.get("strict_rect_black_mask", True))
            candid_big_frame = bool(p.get("candid_big_frame", True))
            keep_group_together = bool(p.get("keep_group_together", True))
            use_selected_masks = bool(p.get("use_selected_masks", False))
            allow_orientation_fallback = bool(p.get("allow_orientation_fallback", False))
            album_mode = str(p.get("album_mode") or "manual").strip()

            # Build EXIF-accurate photo_meta so Photoshop matches V->V, H->H, Candid->Big Half-Sheet, Group->Together!
            caller_meta_map: dict[str, dict[str, Any]] = {}
            raw_meta = p.get("photo_meta")
            if isinstance(raw_meta, list):
                for rm in raw_meta:
                    if isinstance(rm, dict) and rm.get("path"):
                        caller_meta_map[os.path.normcase(os.path.normpath(self._clean_path_str(rm["path"])))] = rm
            raw_kinds = p.get("photo_kinds") if isinstance(p.get("photo_kinds"), dict) else {}
            candid_dir = getattr(self.app, "current_candid_folder", "") if self.app is not None else ""
            candid_dir_norm = os.path.normcase(os.path.normpath(candid_dir)) if candid_dir else ""

            photo_meta: list[dict[str, Any]] = []
            for fp in safe_paths:
                nk = os.path.normcase(os.path.normpath(fp))
                cm = caller_meta_map.get(nk, {})
                probed = self._probe_photo_meta(fp)
                kind_hint = str(cm.get("kind") or raw_kinds.get(fp) or raw_kinds.get(nk) or "").lower()
                in_candid_dir = bool(candid_dir_norm and nk.startswith(candid_dir_norm))
                is_candid = bool(cm.get("is_candid") or kind_hint == "candid" or in_candid_dir or ("candid" in fp.lower()) or album_mode == "candid")
                is_group = bool(cm.get("is_group") or probed.get("is_group"))
                photo_meta.append({
                    "path": fp,
                    "width": int(probed.get("width") or cm.get("width") or 0),
                    "height": int(probed.get("height") or cm.get("height") or 0),
                    "orientation": str(probed.get("orientation") or cm.get("orientation") or ""),
                    "kind": "candid" if is_candid else (kind_hint or "traditional"),
                    "is_candid": is_candid,
                    "is_group": is_group,
                })

            if psd_path:
                open_res = self.ps_bridge.run_action("open_psd", {"psd_path": psd_path})
                if not open_res.get("ok"):
                    return {"status": "error", "action": act, "error": f"Failed to open target PSD: {open_res.get('error') or 'unknown'}"}

            move_to_finishing = bool(p.get("move_to_finishing", True))
            bridge_params = {
                "photo_paths": safe_paths,
                "photo_meta": photo_meta,
                "order": list(range(1, len(safe_paths) + 1)),
                "priority_order": priority_order,
                "partial_fill": partial_fill,
                "allow_fewer_photos": allow_fewer,
                "leave_remaining_empty": leave_empty,
                "exact_psd_only": exact_psd_only,
                "strict_orientation": strict_orientation,
                "strict_rect_black_mask": strict_rect_black_mask,
                "candid_big_frame": candid_big_frame,
                "keep_group_together": keep_group_together,
                "use_selected_masks": use_selected_masks,
                "allow_orientation_fallback": allow_orientation_fallback,
                "move_to_finishing_in_jsx": False,
                "album_mode": album_mode,
                "fill_mode": str(p.get("fill_mode") or "selected_order"),
            }
            if psd_path:
                bridge_params["psd_path"] = psd_path

            res = self.ps_bridge.run_action("place_photos", bridge_params)
            # Only mark/move photos that Photoshop ACTUALLY placed (never touch orientation-skipped photos!)
            actual_placed = res.get("placed_paths")
            if isinstance(actual_placed, list):
                used_to_mark = [str(x) for x in actual_placed if isinstance(x, str)]
            else:
                used_to_mark = list(safe_paths) if res.get("ok") else []

            move_info: dict[str, Any] = {
                "moved_count": 0,
                "moved_paths": [],
                "moved_map": {},
                "finishing_folders": [],
                "errors": [],
            }
            if used_to_mark and move_to_finishing:
                move_info = self._move_files_to_finishing(used_to_mark)
            elif used_to_mark and self.app is not None:
                def _mark_used() -> None:
                    used = getattr(self.app, "used_photos", None)
                    if isinstance(used, set):
                        for fp in used_to_mark:
                            used.add(os.path.normcase(os.path.normpath(fp)))
                        if hasattr(self.app, "_autosave_now"):
                            try:
                                self.app._autosave_now()
                            except Exception:
                                pass
                self._run_on_tk(_mark_used, wait_s=1.5)

            base_msg = str(res.get("message") or "")
            moved_cnt = int(move_info.get("moved_count") or 0)
            if moved_cnt > 0:
                fin_note = f"Moved {moved_cnt} photo(s) to Finishing/."
                base_msg = f"{base_msg} {fin_note}".strip() if base_msg else fin_note
            if move_info.get("errors"):
                err_note = f"Finishing move warning: {'; '.join(move_info['errors'][:2])}"
                base_msg = f"{base_msg} ({err_note})".strip()

            return {
                "status": "ok" if res.get("ok") else "error",
                "action": act,
                "placed_count": len(used_to_mark),
                "placed_paths": used_to_mark,
                "skipped_orientation": res.get("skipped_orientation") or [],
                "moved_to_finishing": moved_cnt,
                "moved_paths": move_info.get("moved_paths") or [],
                "moved_map": move_info.get("moved_map") or {},
                "finishing_folders": move_info.get("finishing_folders") or [],
                "finishing_errors": move_info.get("errors") or [],
                **{k: v for k, v in res.items() if k not in {"placed_paths", "skipped_orientation", "message"}},
                "message": base_msg,
            }

        if act == "move_to_finishing":
            raw_paths = p.get("photo_paths") or p.get("photos") or p.get("paths") or []
            if not isinstance(raw_paths, list) or not raw_paths:
                return {"status": "error", "action": act, "error": "photo_paths list required."}
            roots = self.effective_permitted_roots()
            photo_dirs: list[str] = []
            if self.app is not None:
                for attr in ("current_folder", "current_candid_folder"):
                    d = str(getattr(self.app, attr, "") or "").strip()
                    if d and os.path.isdir(d):
                        photo_dirs.append(d)
            resolved_list: list[str] = []
            rej: list[str] = []
            for x in raw_paths:
                if not isinstance(x, str):
                    continue
                rx, rerr = self._resolve_permitted_file(x, search_dirs=photo_dirs, exts=IMAGE_EXTS, roots=roots)
                if rx:
                    resolved_list.append(rx)
                else:
                    rej.append(rerr or x)
            if not resolved_list:
                return {"status": "error", "action": act, "error": f"No valid permitted photo files found. {'; '.join(rej[:2])}".strip()}
            mv = self._move_files_to_finishing(resolved_list)
            ok = mv["moved_count"] > 0 or not mv["errors"]
            return {
                "status": "ok" if ok else "error",
                "action": act,
                "moved_to_finishing": mv["moved_count"],
                "moved_paths": mv["moved_paths"],
                "moved_map": mv["moved_map"],
                "finishing_folders": mv["finishing_folders"],
                "skipped": mv["skipped"],
                "errors": mv["errors"],
                "message": f"Moved {mv['moved_count']} photo(s) to Finishing/.",
                "error": "; ".join(mv["errors"]),
            }

        if act == "restore_from_finishing":
            raw_paths = p.get("photo_paths") or p.get("photos") or p.get("paths") or []
            if isinstance(p.get("path"), str) and p["path"].strip():
                raw_paths = [p["path"].strip()]
            if not isinstance(raw_paths, list) or not raw_paths:
                return {"status": "error", "action": act, "error": "photo_paths list required."}
            rst = self._restore_files_from_finishing([str(x) for x in raw_paths if isinstance(x, str)])
            ok = rst["restored_count"] > 0 or not rst["errors"]
            return {
                "status": "ok" if ok else "error",
                "action": act,
                "restored_count": rst["restored_count"],
                "restored": rst["restored"],
                "errors": rst["errors"],
                "message": f"Restored {rst['restored_count']} photo(s) from Finishing/.",
                "error": "; ".join(rst["errors"]),
            }

        if act == "open_folder":
            folder = self._clean_path_str(p.get("path") or "")
            if not self._is_within_roots(folder) or not os.path.isdir(folder):
                return {"status": "error", "action": act, "error": f"Folder not permitted or missing: {folder}"}
            try:
                subprocess.Popen(["explorer", os.path.normpath(folder)])
                return {"status": "ok", "action": act, "path": folder, "message": f"Opened folder: {os.path.basename(folder)}"}
            except OSError as exc:
                return {"status": "error", "action": act, "error": str(exc)}

        if act == "stop":
            return self.emergency_stop()

        # Desktop windows for new Studio tools
        if act == "open_design_library":
            if self.app is not None and hasattr(self.app, "open_design_bundle_library"):
                ok, _r, err = self._run_on_tk(self.app.open_design_bundle_library)
                return {"status": "ok" if ok else "error", "action": act, "message": "Design Bundle Library opened." if ok else "", "error": "" if ok else err}
            return {"status": "error", "action": act, "error": "Desktop Studio not available."}

        if act == "open_one_click_queue":
            if self.app is not None and hasattr(self.app, "open_one_click_photo_queue"):
                ok, _r, err = self._run_on_tk(self.app.open_one_click_photo_queue)
                return {"status": "ok" if ok else "error", "action": act, "message": "One-Click Photo Queue opened." if ok else "", "error": "" if ok else err}
            return {"status": "error", "action": act, "error": "Desktop Studio not available."}

        if act == "open_manual_auto":
            if self.app is not None and hasattr(self.app, "open_manual_auto_album"):
                ok, _r, err = self._run_on_tk(self.app.open_manual_auto_album)
                return {"status": "ok" if ok else "error", "action": act, "message": "Manual Auto Album opened." if ok else "", "error": "" if ok else err}
            return {"status": "error", "action": act, "error": "Desktop Studio not available."}

        # Photoshop Quick Bar actions (O / A / SWAP / QUOTE / NAME / FONT)
        jsx_map = {
            "open_oa_bar": ("thaanvi_oa_bar.jsx", ""),
            "oa_open_photos": ("thaanvi_oa_open.jsx", ""),
            "oa_apply_photos": ("thaanvi_oa_apply.jsx", ""),
            "oa_swap_photos": ("thaanvi_oa_swap.jsx", ""),
            "oa_quote_text": ("thaanvi_oa_text.jsx", "$.global.THAANVI_OA_TEXT_MODE='quote';\n"),
            "oa_name_text": ("thaanvi_oa_text.jsx", "$.global.THAANVI_OA_TEXT_MODE='name';\n"),
            "oa_random_font": ("thaanvi_oa_font.jsx", ""),
        }
        if act in jsx_map:
            fname, pre_code = jsx_map[act]
            return self._launch_oa_jsx(act, fname, pre_code)

        return {"status": "error", "action": act, "error": "Action not implemented."}

    def _launch_oa_jsx(self, action_name: str, script_name: str, pre_code: str = "") -> dict[str, Any]:
        target_jsx = self.base_dir / "photoshop" / script_name
        if not target_jsx.is_file():
            return {"status": "error", "action": action_name, "error": f"Script not found: {script_name}"}
        run_path = target_jsx
        if pre_code:
            tmp_jsx = self.base_dir / "photoshop" / f"_remote_{action_name}.jsx"
            safe_p = str(target_jsx).replace("\\", "/").replace("'", "\\'")
            try:
                tmp_jsx.write_text(f"#target photoshop\n{pre_code}$.evalFile(new File('{safe_p}'));\n", encoding="utf-8")
                run_path = tmp_jsx
            except OSError as exc:
                return {"status": "error", "action": action_name, "error": str(exc)}
        ps_exe = _default_find_ps_exe()
        try:
            subprocess.Popen([ps_exe, "-r", str(run_path)], close_fds=True)
            return {"status": "ok", "action": action_name, "message": f"Triggered {action_name} in Photoshop."}
        except OSError as exc:
            return {"status": "error", "action": action_name, "error": str(exc)}

    def list_design_bundles(self, category: str = "All", query: str = "") -> list[dict[str, Any]]:
        """Read isolated design bundles catalog (safe read-only metadata)."""
        try:
            from design_bundle_library import DesignBundleManager
            mgr = DesignBundleManager(str(self.base_dir))
            return mgr.list_designs(
                event_category=category or "All",
                query=query or "",
            )
        except Exception:
            return []

    def emergency_stop(self) -> dict[str, Any]:
        self._emergency_active = True
        qinfo = self.job_queue.emergency_stop()
        if self.app is not None and hasattr(self.app, "_on_escape"):
            self._run_on_tk(self.app._on_escape, wait_s=1.0)
        self.logger.warning("emergency_stop", "Emergency stop triggered from remote.", **qinfo)
        return {
            "status": "ok",
            "action": "emergency_stop",
            "message": "Emergency Stop active. Pending jobs cancelled; active file writes preserved.",
            **qinfo,
        }

    # ----------------- Data Browsers (strictly confined to permitted roots) -----------------

    def list_projects(self) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        pdir = self.base_dir / "Projects"
        if pdir.is_dir():
            for fp in sorted(pdir.glob("*.tproj"), key=lambda x: natural_sort_key(x.name)):
                try:
                    data = json.loads(fp.read_text(encoding="utf-8"))
                    meta = data.get("meta") if isinstance(data.get("meta"), dict) else {}
                    trad_list = data.get("trad_all_paths") if isinstance(data.get("trad_all_paths"), list) else []
                    cand_list = data.get("candid_all_paths") if isinstance(data.get("candid_all_paths"), list) else []
                    out.append({
                        "id": str(fp),
                        "name": meta.get("project_name") or fp.stem,
                        "event_type": meta.get("event_type", "Wedding"),
                        "album_size": meta.get("album_size", "12x36"),
                        "current_sheet": int(data.get("active_sheet_num", 1) or 1),
                        "output_folder": data.get("output_folder", ""),
                        "photo_folder": data.get("current_folder") or data.get("trad_folder") or "",
                        "trad_folder": data.get("current_folder") or data.get("trad_folder") or "",
                        "candid_folder": data.get("current_candid_folder") or data.get("candid_folder") or "",
                        "psd_folder": data.get("current_psd_folder") or data.get("psd_folder") or "",
                        "traditional_count": len(trad_list),
                        "trad_count": len(trad_list),
                        "candid_count": len(cand_list),
                        "status": meta.get("status", "Designing"),
                        "path": str(fp),
                    })
                except Exception:
                    continue
        return out

    @staticmethod
    def _probe_photo_meta(file_path: str) -> dict[str, Any]:
        """Fast header-only EXIF-aware image dimension/orientation/group probe."""
        name = os.path.basename(file_path).lower()
        is_group = bool(re.search(r"(^|[\s_\-\.])(group|grp|family|fam|stage|crowd|team)($|[\s_\-\.0-9])", name))
        w, h = 0, 0
        orient = ""
        try:
            with Image.open(file_path) as im:
                w, h = im.size
                try:
                    exif = im.getexif()
                    if exif and exif.get(274, 1) in (5, 6, 7, 8):
                        w, h = h, w
                except Exception:
                    pass
            if w > 0 and h > 0:
                ratio = w / float(h)
                orient = "H" if ratio > 1.06 else ("V" if ratio < 0.94 else "S")
        except Exception:
            pass
        return {"width": int(w), "height": int(h), "orientation": orient, "is_group": is_group}

    def _collect_known_photo_folders(self) -> list[str]:
        folders: list[str] = []
        seen: set[str] = set()
        candidates: list[str] = []
        if self.app is not None:
            for attr in ("current_folder", "current_candid_folder"):
                d = str(getattr(self.app, attr, "") or "").strip()
                if d:
                    candidates.append(d)
        for p in self.list_projects():
            for k in ("trad_folder", "candid_folder"):
                d = str(p.get(k) or "").strip()
                if d:
                    candidates.append(d)
        for d in candidates:
            if os.path.isdir(d):
                nk = self._norm_abs(d)
                if nk not in seen:
                    seen.add(nk)
                    folders.append(d)
        return folders

    def _collect_known_psd_folders(self) -> list[str]:
        folders: list[str] = []
        seen: set[str] = set()
        candidates: list[str] = []
        if self.app is not None:
            d = str(getattr(self.app, "current_psd_folder", "") or "").strip()
            if d:
                candidates.append(d)
        for sub in ("templates", "PSD"):
            candidates.append(str(self.base_dir / sub))
        for p in self.list_projects():
            d = str(p.get("psd_folder") or "").strip()
            if d:
                candidates.append(d)
        # Also include immediate subfolders of active PSD folder & templates
        expanded: list[str] = list(candidates)
        for base in candidates:
            if os.path.isdir(base):
                try:
                    for name in sorted(os.listdir(base), key=natural_sort_key):
                        sub = os.path.join(base, name)
                        if os.path.isdir(sub) and name.lower() not in {".preview_cache", "__pycache__", ".git"}:
                            expanded.append(sub)
                except OSError:
                    pass
        for d in expanded:
            if os.path.isdir(d):
                nk = self._norm_abs(d)
                if nk not in seen:
                    seen.add(nk)
                    folders.append(d)
        return folders

    def browse_photos(self, kind: str = "trad", query: str = "", folder_override: str = "", limit: int = 120) -> dict[str, Any]:
        roots = self.effective_permitted_roots()
        norm_kind = str(kind or "all").lower().strip()
        if norm_kind.startswith("cand"):
            norm_kind = "candid"
        elif norm_kind.startswith("trad"):
            norm_kind = "trad"
        else:
            norm_kind = "all"

        target_dirs: list[tuple[str, str]] = []  # (dir_path, default_kind)
        if folder_override:
            clean_ov = self._clean_path_str(folder_override)
            if not self._is_within_roots(clean_ov, roots):
                return {"status": "error", "error": f"Folder is outside permitted studio directories: {clean_ov}"}
            if os.path.isdir(clean_ov):
                self._remember_dir(clean_ov)
                target_dirs.append((clean_ov, "candid" if norm_kind == "candid" else "trad"))
        elif self.app is not None:
            trad_dir = str(getattr(self.app, "current_folder", "") or "").strip()
            cand_dir = str(getattr(self.app, "current_candid_folder", "") or "").strip()
            if norm_kind in ("trad", "all") and trad_dir and os.path.isdir(trad_dir):
                self._remember_dir(trad_dir)
                target_dirs.append((trad_dir, "trad"))
            if norm_kind in ("candid", "all") and cand_dir and os.path.isdir(cand_dir):
                self._remember_dir(cand_dir)
                if not any(self._norm_abs(d) == self._norm_abs(cand_dir) for d, _ in target_dirs):
                    target_dirs.append((cand_dir, "candid"))

        folders_list = self._collect_known_photo_folders()
        primary_folder = target_dirs[0][0] if target_dirs else ""
        if not target_dirs:
            return {"status": "ok", "folder": primary_folder, "folders": folders_list, "items": [], "total": 0}

        q = str(query or "").strip().lower()
        q_digits = re.sub(r"\D+", "", q)
        items: list[dict[str, Any]] = []
        seen_files: set[str] = set()
        used = getattr(self.app, "used_photos", set()) if self.app is not None else set()
        for tdir, def_kind in target_dirs:
            for dp, dns, fns in os.walk(tdir):
                dns[:] = sorted(d for d in dns if d.lower() not in {"output", ".preview_cache", "__pycache__", "deleted_duplicates", "finishing", "finished"})
                for fn in sorted(fns, key=natural_sort_key):
                    ext = os.path.splitext(fn)[1].lower()
                    if ext not in IMAGE_EXTS:
                        continue
                    if q:
                        stem = os.path.splitext(fn)[0].lower()
                        matched = (q in stem)
                        if not matched and q_digits:
                            nums = re.findall(r"\d+", stem)
                            matched = any(n.endswith(q_digits) for n in nums)
                        if not matched:
                            continue
                    full = os.path.join(dp, fn)
                    nk = os.path.normcase(os.path.normpath(full))
                    if nk in seen_files:
                        continue
                    seen_files.add(nk)
                    meta = self._probe_photo_meta(full)
                    is_candid = (def_kind == "candid") or ("candid" in full.lower())
                    items.append({
                        "name": fn,
                        "path": full,
                        "folder": tdir,
                        "kind": "candid" if is_candid else "traditional",
                        "used": nk in used,
                        "width": meta["width"],
                        "height": meta["height"],
                        "orientation": meta["orientation"],
                        "is_candid": is_candid,
                        "is_group": meta["is_group"],
                    })
                    if len(items) >= limit:
                        break
                if len(items) >= limit:
                    break
            if len(items) >= limit:
                break
        return {"status": "ok", "folder": primary_folder, "folders": folders_list, "items": items, "total": len(items)}

    def find_photos_by_ending_numbers(self, numbers: list[str], folders: list[str] | None = None) -> dict[str, Any]:
        """Match ending digits accurately across active Trad/Candid folders. Flags duplicates."""
        roots = self.effective_permitted_roots()
        search_dirs: list[str] = []
        if folders:
            search_dirs = [f for f in folders if f and os.path.isdir(f) and self._is_within_roots(f, roots)]
        elif self.app is not None:
            for attr in ("current_folder", "current_candid_folder"):
                d = getattr(self.app, attr, "")
                if d and os.path.isdir(d) and d not in search_dirs:
                    search_dirs.append(d)

        all_files: list[str] = []
        seen_f: set[str] = set()
        for sd in search_dirs:
            for dp, dns, fns in os.walk(sd):
                dns[:] = sorted(d for d in dns if d.lower() not in {"output", ".preview_cache", "__pycache__", "deleted_duplicates", "finishing", "finished"})
                for fn in sorted(fns, key=natural_sort_key):
                    if os.path.splitext(fn)[1].lower() in IMAGE_EXTS:
                        full = os.path.join(dp, fn)
                        nk = os.path.normcase(full)
                        if nk not in seen_f:
                            seen_f.add(nk)
                            all_files.append(full)

        resolved: list[str] = []
        missing: list[str] = []
        ambiguous: dict[str, list[str]] = {}
        for raw_num in numbers:
            digits = re.sub(r"\D+", "", str(raw_num))
            if not digits:
                continue
            matches = []
            for fp in all_files:
                stem = os.path.splitext(os.path.basename(fp))[0]
                runs = re.findall(r"\d+", stem)
                if runs and (runs[-1] == digits or runs[-1].endswith(digits)):
                    matches.append(fp)
            if len(matches) == 1:
                resolved.append(matches[0])
            elif len(matches) > 1:
                ambiguous[digits] = matches
            else:
                missing.append(digits)

        return {"resolved": resolved, "missing": missing, "ambiguous": ambiguous, "searched_dirs": search_dirs}

    def browse_psds(self, query: str = "", folder_override: str = "", limit: int = 120) -> dict[str, Any]:
        roots = self.effective_permitted_roots()
        target_dir = ""
        if folder_override:
            clean_ov = self._clean_path_str(folder_override)
            if not self._is_within_roots(clean_ov, roots):
                return {"status": "error", "error": f"PSD folder outside permitted directories: {clean_ov}"}
            target_dir = clean_ov
        elif self.app is not None:
            target_dir = getattr(self.app, "current_psd_folder", "") or str(self.base_dir / "templates")
        else:
            target_dir = str(self.base_dir / "templates")

        folders_list = self._collect_known_psd_folders()
        if not target_dir or not os.path.isdir(target_dir):
            return {"status": "ok", "folder": target_dir, "folders": folders_list, "items": [], "total": 0}

        # Remember scanned PSD folder so open_psd / place_photos always permit files inside it
        self._remember_dir(target_dir)

        q = str(query or "").strip().lower()
        items: list[dict[str, Any]] = []
        try:
            from psd_names import parse_psd_meta
        except Exception:
            parse_psd_meta = lambda fn: ("", 0)

        for dp, dns, fns in os.walk(target_dir):
            dns[:] = sorted(d for d in dns if d.lower() not in {".preview_cache", "__pycache__", ".git"})
            for fn in sorted(fns, key=natural_sort_key):
                if not fn.lower().endswith(".psd"):
                    continue
                if q and q not in fn.lower():
                    continue
                sz, fr = parse_psd_meta(fn)
                full_psd = os.path.join(dp, fn)
                self._remember_dir(dp)
                items.append({
                    "name": fn,
                    "path": full_psd,
                    "folder": os.path.basename(dp),
                    "size": sz or "",
                    "frames": int(fr or 0),
                })
                if len(items) >= limit:
                    break
            if len(items) >= limit:
                break
        return {"status": "ok", "folder": target_dir, "folders": folders_list, "items": items, "total": len(items)}

    def find_nth_psd(self, index_1based: int, folder_hint: str = "") -> dict[str, Any]:
        """Find the Nth PSD using deterministic natural filename sorting."""
        target_dir = ""
        if folder_hint:
            fr = self.find_folder_fuzzy(folder_hint)
            if fr["status"] == "ok":
                target_dir = fr["path"]
            elif fr["status"] == "ambiguous":
                return fr
        res = self.browse_psds(folder_override=target_dir, limit=1000)
        if res.get("status") != "ok":
            return res
        items = res.get("items") or []
        if not items:
            return {"status": "error", "error": f"No PSD files found in {res.get('folder') or 'PSD folder'}."}
        idx = int(index_1based) - 1
        if idx < 0 or idx >= len(items):
            return {"status": "error", "error": f"PSD #{index_1based} out of range (found {len(items)} PSDs)."}
        return {"status": "ok", "item": items[idx], "folder": res.get("folder"), "total": len(items)}

    def find_folder_fuzzy(self, query: str) -> dict[str, Any]:
        """Search permitted roots for matching folder names (asks confirmation if ambiguous)."""
        q = str(query or "").strip().lower()
        if not q:
            return {"status": "error", "error": "Folder query is empty."}
        q_compact = re.sub(r"[^a-z0-9]+", "", q)

        candidates: list[tuple[int, str]] = []
        seen: set[str] = set()
        for root in self.effective_permitted_roots():
            if not os.path.isdir(root):
                continue
            for dp, dns, _fns in os.walk(root):
                # Limit walk depth for responsiveness
                depth = os.path.relpath(dp, root).count(os.sep)
                if depth >= 3:
                    dns[:] = []
                dns[:] = [d for d in dns if d.lower() not in {".preview_cache", "__pycache__", ".git", "node_modules"}]
                for check_dir in [dp] + [os.path.join(dp, d) for d in dns]:
                    nk = os.path.normcase(check_dir)
                    if nk in seen:
                        continue
                    seen.add(nk)
                    bn = os.path.basename(check_dir).lower()
                    bn_c = re.sub(r"[^a-z0-9]+", "", bn)
                    score = 0
                    if bn == q or bn_c == q_compact:
                        score = 100
                    elif q in bn or (q_compact and q_compact in bn_c):
                        score = 75
                    elif bn_c and q_compact and (bn_c in q_compact):
                        score = 50
                    if score > 0:
                        candidates.append((score, check_dir))

        if not candidates:
            return {"status": "error", "error": f"No permitted folder matched '{query}'."}
        candidates.sort(key=lambda t: (-t[0], natural_sort_key(t[1])))
        top_score = candidates[0][0]
        top_matches = [p for sc, p in candidates if sc == top_score]
        if len(top_matches) == 1 or top_score == 100:
            return {"status": "ok", "path": top_matches[0], "name": os.path.basename(top_matches[0])}
        return {
            "status": "ambiguous",
            "candidates": top_matches[:8],
            "error": f"Multiple folders matched '{query}'.",
        }

    def get_latest_preview_info(self) -> dict[str, Any]:
        out_dir = getattr(self.app, "current_output_folder", "") if self.app is not None else ""
        out_dir = out_dir or str(self.base_dir / "output")
        imgs: list[str] = []
        for sub in (out_dir, os.path.join(out_dir, "PSD")):
            if os.path.isdir(sub):
                for fn in os.listdir(sub):
                    if fn.lower().endswith((".jpg", ".jpeg", ".png")):
                        imgs.append(os.path.join(sub, fn))
        if not imgs:
            return {"has_preview": False, "name": "", "path": ""}
        imgs.sort(key=lambda p: os.path.getmtime(p))
        latest = imgs[-1]
        return {"has_preview": True, "name": os.path.basename(latest), "path": latest}

    def submit_sheet_approval(self, sheet_name: str, state: str, note: str = "") -> dict[str, Any]:
        out_dir = getattr(self.app, "current_output_folder", "") if self.app is not None else ""
        out_dir = out_dir or str(self.base_dir / "output")
        if not sheet_name:
            prev = self.get_latest_preview_info()
            sheet_name = prev.get("name", "")
        if not sheet_name:
            return {"status": "error", "error": "No sheet preview available to approve/reject."}
        try:
            import album_extras
            data = album_extras.load_approvals(out_dir)
            data[sheet_name] = {"state": state, "note": note, "updated_at": time.strftime("%Y-%m-%dT%H:%M:%S")}
            album_extras.save_approvals(out_dir, data)
            return {"status": "ok", "name": sheet_name, "state": state, "message": f"{sheet_name} marked {state.upper()}."}
        except Exception as exc:
            return {"status": "error", "error": str(exc)}

    def get_thumbnail_jpeg(self, file_path: str, max_side: int = 320) -> tuple[bytes, str] | None:
        search_dirs: list[str] = []
        if self.app is not None:
            for attr in ("current_psd_folder", "current_folder", "current_candid_folder", "current_output_folder"):
                d = str(getattr(self.app, attr, "") or "").strip()
                if d:
                    search_dirs.append(d)
        resolved, _err = self._resolve_permitted_file(file_path, search_dirs=search_dirs)
        if not resolved:
            return None
        try:
            if resolved.lower().endswith(".psd"):
                from core.template_inspector import extract_psd_thumbnail
                tpath = extract_psd_thumbnail(resolved, self.base_dir / ".preview_cache")
                src = tpath if tpath and os.path.isfile(tpath) else ""
                if not src:
                    return None
            else:
                src = resolved
            with Image.open(src) as im:
                im = ImageOps.exif_transpose(im).convert("RGB")
                im.thumbnail((max_side, max_side), Image.Resampling.BILINEAR)
                buf = io.BytesIO()
                im.save(buf, "JPEG", quality=84 if max_side >= 800 else 78)
                return (buf.getvalue(), "image/jpeg")
        except Exception:
            return None

    def get_full_status(self, conn_info: dict[str, Any]) -> dict[str, Any]:
        metrics = get_system_metrics(self.base_dir)
        ps_running = is_photoshop_running()
        proj_meta = getattr(self.app, "project_meta", {}) if self.app is not None else {}
        cur_sheet = f"{int(getattr(self.app, '_active_sheet_num', 1) or 1):03d}" if self.app is not None else "001"
        active_job = self.job_queue.current_job()
        trad_dir = getattr(self.app, "current_folder", "") if self.app is not None else ""
        cand_dir = getattr(self.app, "current_candid_folder", "") if self.app is not None else ""
        psd_dir = getattr(self.app, "current_psd_folder", "") if self.app is not None else ""
        out_dir = getattr(self.app, "current_output_folder", "") if self.app is not None else ""
        trad_count = len(getattr(self.app, "trad_all_paths", []) or []) if self.app is not None else 0
        cand_count = len(getattr(self.app, "candid_all_paths", []) or []) if self.app is not None else 0
        used_count = len(getattr(self.app, "used_photos", set()) or set()) if self.app is not None else 0
        active_doc = str(self._last_doc_status.get("document") or "")
        return {
            "status": "ok",
            "pc_online": True,
            "photoshop_running": ps_running,
            "emergency_stop": self._emergency_active,
            "active_document": active_doc,
            "connection": conn_info,
            "project": {
                "name": proj_meta.get("project_name", "") or "(No Project)",
                "event_type": proj_meta.get("event_type", "Wedding"),
                "album_size": proj_meta.get("album_size", "12x36"),
                "current_sheet": cur_sheet,
                "output_folder": out_dir,
                "photo_folder": trad_dir,
                "trad_folder": trad_dir,
                "candid_folder": cand_dir,
                "psd_folder": psd_dir,
                "trad_count": trad_count,
                "traditional_count": trad_count,
                "candid_count": cand_count,
                "used_count": used_count,
            },
            "document": self._last_doc_status,
            "current_job": active_job,
            "preview": self.get_latest_preview_info(),
            "metrics": metrics,
        }
