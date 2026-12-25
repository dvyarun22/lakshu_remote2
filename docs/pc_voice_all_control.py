"""
Drop-in helper for your Windows THAANVI Album Studio Python server.

Enables ALL-PC Voice Control from THAANVI Mobile Studio Pro:
  - Unicode text dictation (Tamil + English) into ANY focused input box,
    including Photoshop Generative Fill prompt box, Save As filename, Chrome, etc.
  - Hotkeys: Ctrl+Shift+S (Save As), Ctrl+Alt+S (Save a Copy), Ctrl+S, Ctrl+Z,
    F7 (Layers), Enter, Esc, Alt+Tab, Win+D, Win+R, etc.
  - Optional: launch apps from voice commands.

Install dependencies on Windows:
    pip install pyautogui pyperclip

Wire into your existing POST /touch handler:
    from pc_voice_all_control import handle_touch_payload
    result = handle_touch_payload(payload)
    return jsonify(result)
"""

import subprocess
import time

try:
    import pyautogui
    import pyperclip
except ImportError as exc:
    raise RuntimeError(
        "Install pyautogui and pyperclip on Windows: pip install pyautogui pyperclip"
    ) from exc

KEY_MAP = {
    "ctrl": "ctrl",
    "control": "ctrl",
    "shift": "shift",
    "alt": "alt",
    "win": "win",
    "meta": "win",
    "enter": "enter",
    "return": "enter",
    "esc": "esc",
    "escape": "esc",
    "tab": "tab",
    "space": "space",
    "backspace": "backspace",
    "delete": "delete",
    "up": "up",
    "down": "down",
    "left": "left",
    "right": "right",
}


def type_unicode_text(text: str, press_enter: bool = False) -> dict:
    """Pastes Tamil/English Unicode text into the currently focused PC input box."""
    clean = (text or "").strip()
    if not clean:
        return {"ok": False, "error": "Empty text"}

    old_clip = None
    try:
        old_clip = pyperclip.paste()
    except Exception:
        pass

    pyperclip.copy(clean)
    time.sleep(0.08)
    pyautogui.hotkey("ctrl", "v")
    time.sleep(0.12)

    if press_enter:
        pyautogui.press("enter")

    if old_clip is not None:
        try:
            time.sleep(0.15)
            pyperclip.copy(old_clip)
        except Exception:
            pass

    return {
        "ok": True,
        "typed": clean,
        "press_enter": press_enter,
        "reply_tamil": (
            f'"{clean}" டைப் பண்ணி Generate (Enter) அனுப்பியாச்சு.'
            if press_enter
            else f'"{clean}" டைப் பண்ணியாச்சு.'
        ),
    }


def press_hotkey(keys: list) -> dict:
    """Executes single keys or key combinations like ['ctrl', 'shift', 's']."""
    norm = [KEY_MAP.get(str(k).lower().strip(), str(k).lower().strip()) for k in keys if str(k).strip()]
    if not norm:
        return {"ok": False, "error": "No keys provided"}
    if len(norm) == 1:
        pyautogui.press(norm[0])
    else:
        pyautogui.hotkey(*norm)
    return {
        "ok": True,
        "hotkey": "+".join(norm),
        "reply_tamil": f"{' + '.join(k.upper() for k in norm)} அழுத்தியாச்சு.",
    }


def handle_touch_payload(payload: dict) -> dict:
    """Handles extended POST /touch payloads (text dictation + hotkeys + mouse)."""
    event_type = str(payload.get("type", "")).lower().strip()

    if event_type == "text":
        return type_unicode_text(
            payload.get("text", ""),
            press_enter=bool(payload.get("press_enter", False)),
        )

    if event_type == "hotkey":
        return press_hotkey(payload.get("keys", []))

    if event_type == "open_app":
        app = str(payload.get("app", "")).lower().strip()
        allowed = {
            "photoshop": "photoshop",
            "chrome": "chrome",
            "explorer": "explorer",
            "notepad": "notepad",
        }
        cmd = allowed.get(app)
        if not cmd:
            return {"ok": False, "error": f"App not allowed: {app}"}
        subprocess.Popen(["cmd", "/c", "start", "", cmd])
        return {"ok": True, "reply_tamil": f"{app} open பண்ணியாச்சு."}

    # Pass tap / double_tap / right_click / drag / scroll to your existing mouse handler.
    return {"ok": False, "error": f"Delegate event_type '{event_type}' to existing mouse handler"}
