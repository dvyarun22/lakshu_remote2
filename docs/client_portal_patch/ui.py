"""Dark-theme Tkinter Studio Manager UI for THAANVI Client Proofing & 3D Flipbook Portal."""

from __future__ import annotations

import os
import math
import queue
import re
import tkinter as tk
import webbrowser
from tkinter import filedialog, messagebox, ttk
from typing import Any, Callable, Dict, List, Optional

from PIL import Image, ImageOps, ImageTk

from . import cloud_publisher, storage, tunnel, watermark
from .server import PortalServerManager

BG_MAIN = "#0f1117"
BG_PANEL = "#161a24"
BG_CARD = "#1e2433"
BG_INPUT = "#111520"
BORDER = "#2d354b"
GOLD = "#f5c542"
TEXT = "#eef1f7"
MUTED = "#9aa4bd"
OK_COLOR = "#16a34a"
WARN_COLOR = "#f59e0b"
ERR_COLOR = "#f87171"
ACCENT = "#38bdf8"

_SERVER = PortalServerManager()
_TUNNEL = tunnel.CloudflareTunnelManager()


class ClientPortalManagerWindow:
    """Studio Manager dashboard for client projects, live server, tunnel, and corrections inbox."""

    def __init__(self, app: Any) -> None:
        self.app = app
        self.win = tk.Toplevel(app.root)
        self.win.title("THAANVI Client Proofing Portal – Studio Manager")
        sw = max(1100, self.win.winfo_screenwidth())
        sh = max(680, self.win.winfo_screenheight())
        w = min(1360, sw - 36)
        h = min(840, sh - 60)
        self.win.geometry(f"{w}x{h}+{max(6, (sw - w) // 2)}+{max(6, (sh - h) // 3)}")
        self.win.minsize(1020, 620)
        self.win.configure(bg=BG_MAIN)
        self.win.protocol("WM_DELETE_WINDOW", self._on_close)

        self._ui_queue: "queue.Queue[Callable[[], None]]" = queue.Queue()
        self._pump_id: Optional[str] = None
        self._poll_id: Optional[str] = None
        self._editing_slug: str = ""
        self._selected_slug: str = ""
        self._projects: List[Dict[str, Any]] = []
        self._slug_auto_locked = False

        settings = storage.get_settings()
        self.port_var = tk.StringVar(value=str(settings.get("port") or 8780))
        self.client_name_var = tk.StringVar(value="")
        self.event_title_var = tk.StringVar(value="")
        self.studio_name_var = tk.StringVar(value=storage.DEFAULT_STUDIO_NAME)
        self.slug_var = tk.StringVar(value="")
        self.pin_var = tk.StringVar(value=storage.generate_pin())
        self.upload_dir_var = tk.StringVar(value="")
        self.output_dir_var = tk.StringVar(value="")
        self.target_sheets_var = tk.StringVar(value="40")
        self.stage_var = tk.StringVar(value="Designing")
        self.allow_upload_var = tk.BooleanVar(value=True)
        self.allow_approval_var = tk.BooleanVar(value=True)
        self.allow_screenshot_var = tk.BooleanVar(value=False)  # STRICT BLOCK by default!
        self.watermark_enabled_var = tk.BooleanVar(value=False)  # OFF by default (clean photos!)
        self.whatsapp_var = tk.StringVar(value="")
        self.studio_wa_var = tk.StringVar(value=str(settings.get("studio_whatsapp") or ""))
        self.active_url_var = tk.StringVar(value="(Start server to generate link)")
        self._cloud_busy = False
        self._pc_prev_idx = 0  # 0=Cover, 1..N=Sheets
        self._pc_prev_tk: Optional[ImageTk.PhotoImage] = None
        self._generating = False
        self._playing_voice_key: str = ""
        self._playing_voice_timer: Optional[str] = None

        self._build_ui()
        self._reload_projects(select_first=True)
        self._refresh_server_status()
        self._start_pumps()

        # Auto-unique slug when typing Event Title / Client Name for a NEW project
        self.event_title_var.trace_add("write", lambda *_: self._maybe_auto_slug())
        self.client_name_var.trace_add("write", lambda *_: self._maybe_auto_slug())
        self.win.lift()
        self.win.focus_force()

    # ---------------- Thread-safe UI Queue ----------------
    def _ui_post(self, fn: Callable[[], None]) -> None:
        self._ui_queue.put(fn)

    def _start_pumps(self) -> None:
        def _drain():
            try:
                while True:
                    fn = self._ui_queue.get_nowait()
                    try:
                        fn()
                    except Exception:
                        pass
            except queue.Empty:
                pass
            try:
                if self.win.winfo_exists():
                    self._pump_id = self.win.after(80, _drain)
            except Exception:
                self._pump_id = None

        def _periodic():
            try:
                if self.win.winfo_exists():
                    self._refresh_selected_live_stats()
                    self._refresh_server_status()
                    self._poll_id = self.win.after(4000, _periodic)
            except Exception:
                self._poll_id = None

        _drain()
        self._poll_id = self.win.after(4000, _periodic)

    def _btn(self, parent, text, cmd, bg="#293249", fg=TEXT, px=9, py=4, fs=8):
        return tk.Button(
            parent, text=text, command=cmd, bg=bg, fg=fg, relief="flat", bd=0,
            padx=px, pady=py, font=("Segoe UI", fs, "bold"), cursor="hand2",
            activebackground=GOLD, activeforeground="#111318",
        )

    def _build_ui(self) -> None:
        # Header
        hdr = tk.Frame(self.win, bg=BG_PANEL, padx=12, pady=8, highlightthickness=1, highlightbackground=BORDER)
        hdr.pack(fill="x")
        tk.Label(hdr, text="CLIENT PORTAL", bg="#7c3aed", fg="#fff", font=("Segoe UI", 9, "bold"), padx=9, pady=2).pack(side="left", padx=(0, 8))
        tk.Label(hdr, text="THAANVI Client Proofing & 3D Flipbook Portal — Studio Manager", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 10, "bold")).pack(side="left")
        self.hdr_status_lbl = tk.Label(hdr, text="Server: STOPPED", bg=BG_PANEL, fg=ERR_COLOR, font=("Segoe UI", 9, "bold"))
        self.hdr_status_lbl.pack(side="right", padx=6)

        # Bottom status bar
        bot = tk.Frame(self.win, bg=BG_PANEL, padx=12, pady=5, highlightthickness=1, highlightbackground=BORDER)
        bot.pack(side="bottom", fill="x")
        self.status_lbl = tk.Label(
            bot,
            text="Ready — Create a client project, pick Upload & Output Sheets folders, start Server, and copy WhatsApp link.",
            bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 8), anchor="w",
        )
        self.status_lbl.pack(side="left", fill="x", expand=True)

        # Main Paned Layout: Left (Projects List) | Right (Server + Form + Inbox)
        main = tk.PanedWindow(self.win, orient="horizontal", bg=BORDER, sashwidth=4)
        main.pack(fill="both", expand=True, padx=6, pady=6)

        # ---------- LEFT PANEL: Projects List ----------
        left = tk.Frame(main, bg=BG_PANEL, width=300, highlightthickness=1, highlightbackground=BORDER)
        main.add(left, minsize=250)

        lh = tk.Frame(left, bg="#121620", padx=8, pady=6)
        lh.pack(fill="x")
        tk.Label(lh, text="CLIENT PROJECTS", bg="#121620", fg=GOLD, font=("Segoe UI", 9, "bold")).pack(side="left")
        self._btn(lh, "+ New", self._new_project_form, bg=OK_COLOR, fg="#fff", px=8, py=2, fs=7).pack(side="right")
        self._btn(lh, "↻", lambda: self._reload_projects(keep_sel=True), bg="#293249", fg=TEXT, px=6, py=2, fs=7).pack(side="right", padx=3)

        list_wrap = tk.Frame(left, bg=BG_PANEL)
        list_wrap.pack(fill="both", expand=True, padx=6, pady=6)
        self.proj_canvas = tk.Canvas(list_wrap, bg=BG_PANEL, highlightthickness=0, bd=0)
        p_vsb = ttk.Scrollbar(list_wrap, orient="vertical", command=self.proj_canvas.yview)
        self.proj_inner = tk.Frame(self.proj_canvas, bg=BG_PANEL)
        self._proj_win = self.proj_canvas.create_window((0, 0), window=self.proj_inner, anchor="nw")
        self.proj_canvas.configure(yscrollcommand=p_vsb.set)
        self.proj_canvas.pack(side="left", fill="both", expand=True)
        p_vsb.pack(side="right", fill="y")
        self.proj_inner.bind("<Configure>", lambda _e: self.proj_canvas.configure(scrollregion=self.proj_canvas.bbox("all")))
        self.proj_canvas.bind("<Configure>", lambda e: self.proj_canvas.itemconfigure(self._proj_win, width=e.width))

        lfoot = tk.Frame(left, bg="#121620", padx=6, pady=5)
        lfoot.pack(fill="x")
        self._btn(lfoot, "Delete Selected", self._delete_selected_project, bg="#7f1d1d", fg="#fff", px=8, py=3, fs=7).pack(fill="x")

        # ---------- RIGHT PANEL ----------
        right = tk.Frame(main, bg=BG_MAIN)
        main.add(right, minsize=720)

        # 1) Live Server & Cloudflare Public Link Panel
        srv_box = tk.Frame(right, bg=BG_PANEL, padx=10, pady=8, highlightthickness=1, highlightbackground=GOLD)
        srv_box.pack(fill="x", pady=(0, 6))

        sr1 = tk.Frame(srv_box, bg=BG_PANEL)
        sr1.pack(fill="x")
        tk.Label(sr1, text="LIVE SERVER & PUBLIC LINK", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 9, "bold")).pack(side="left")
        tk.Label(sr1, text="Port:", bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 8)).pack(side="left", padx=(14, 3))
        tk.Entry(sr1, textvariable=self.port_var, width=6, bg=BG_INPUT, fg=GOLD, insertbackground=GOLD, relief="flat", justify="center").pack(side="left", ipady=2)

        self.srv_toggle_btn = self._btn(sr1, "▶ Start Portal Server", self._toggle_server, bg=OK_COLOR, fg="#fff", px=11, py=4)
        self.srv_toggle_btn.pack(side="left", padx=(10, 4))
        self.tunnel_btn = self._btn(sr1, "☁ Start Public Link (Cloudflare)", self._toggle_tunnel, bg="#0284c7", fg="#fff", px=10, py=4)
        self.tunnel_btn.pack(side="left", padx=4)
        self._btn(sr1, "🌐 Open Preview", self._open_in_browser, bg="#334155", fg=TEXT, px=9, py=4).pack(side="right", padx=2)
        self._btn(sr1, "🎬 3D Video Studio", self._open_video_studio, bg="#d97706", fg="#111318", px=10, py=4).pack(side="right", padx=3)
        self._btn(sr1, "💬 Send WhatsApp", self._send_whatsapp_direct, bg="#15803d", fg="#fff", px=10, py=4).pack(side="right", padx=3)
        self._btn(sr1, "Copy WA Msg", self._copy_whatsapp_message, bg="#1e3a5f", fg=TEXT, px=8, py=4).pack(side="right", padx=2)

        url_row = tk.Frame(srv_box, bg=BG_PANEL)
        url_row.pack(fill="x", pady=(6, 2))
        tk.Label(url_row, text="Active URL:", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 8, "bold")).pack(side="left", padx=(0, 6))
        self.url_entry = tk.Entry(
            url_row, textvariable=self.active_url_var, state="readonly",
            readonlybackground=BG_INPUT, fg=ACCENT, font=("Consolas", 9, "bold"), relief="flat",
        )
        self.url_entry.pack(side="left", fill="x", expand=True, ipady=4)
        self._btn(url_row, "📋 Copy Link", self._copy_active_url, bg="#2563eb", fg="#fff", px=10, py=3, fs=8).pack(side="left", padx=(6, 0))

        # Permanent 24/7 Cloud Hosting row (GitHub Pages — stays LIVE even when PC is OFF!)
        cloud_row = tk.Frame(srv_box, bg="#111827", padx=8, pady=5, highlightthickness=1, highlightbackground="#334155")
        cloud_row.pack(fill="x", pady=(4, 2))
        self.cloud_badge_lbl = tk.Label(
            cloud_row, text="☁ 24/7 CLOUD: NOT PUBLISHED", bg="#111827", fg=MUTED,
            font=("Segoe UI", 8, "bold"),
        )
        self.cloud_badge_lbl.pack(side="left", padx=(0, 10))
        self.cloud_pub_btn = self._btn(
            cloud_row, "☁ Publish Permanent Link (24/7)", self._publish_cloud_album,
            bg="#7c3aed", fg="#fff", px=10, py=3, fs=8,
        )
        self.cloud_pub_btn.pack(side="left", padx=2)
        self.cloud_close_btn = self._btn(
            cloud_row, "🔒 Close Cloud Link", self._close_cloud_album,
            bg="#7f1d1d", fg="#fff", px=9, py=3, fs=8,
        )
        self.cloud_close_btn.pack(side="left", padx=4)
        self.local_toggle_btn = self._btn(
            cloud_row, "⏸ Stop Local Link", self._toggle_local_link_active,
            bg="#334155", fg=WARN_COLOR, px=8, py=3, fs=7,
        )
        self.local_toggle_btn.pack(side="left", padx=4)
        tk.Label(cloud_row, text="Studio WA #:", bg="#111827", fg=MUTED, font=("Segoe UI", 7, "bold")).pack(side="left", padx=(10, 3))
        tk.Entry(
            cloud_row, textvariable=self.studio_wa_var, width=13,
            bg=BG_INPUT, fg=TEXT, insertbackground=GOLD, relief="flat", font=("Segoe UI", 8),
        ).pack(side="left", ipady=2)
        self._btn(cloud_row, "Open Cloud", self._open_cloud_url, bg="#1e3a5f", fg=ACCENT, px=8, py=2, fs=7).pack(side="right")

        self.tunnel_hint_lbl = tk.Label(
            srv_box, text="", bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 7), anchor="w",
        )
        self.tunnel_hint_lbl.pack(fill="x")

        # 2) Project Create / Edit Form
        form = tk.Frame(right, bg=BG_PANEL, padx=10, pady=8, highlightthickness=1, highlightbackground=BORDER)
        form.pack(fill="x", pady=(0, 6))

        fh = tk.Frame(form, bg=BG_PANEL)
        fh.pack(fill="x", pady=(0, 6))
        self.form_title_lbl = tk.Label(fh, text="CREATE / EDIT CLIENT PROJECT", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 9, "bold"))
        self.form_title_lbl.pack(side="left")
        self._btn(fh, "Save Project", self._save_form, bg=GOLD, fg="#111318", px=14, py=4).pack(side="right")
        self._btn(fh, "+ Save As New", lambda: self._save_form(force_new=True), bg=OK_COLOR, fg="#fff", px=11, py=4).pack(side="right", padx=(0, 6))

        grid = tk.Frame(form, bg=BG_PANEL)
        grid.pack(fill="x")
        for c in (1, 3, 5):
            grid.columnconfigure(c, weight=1)

        def _lbl(r, c, txt):
            tk.Label(grid, text=txt, bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 8, "bold"), anchor="w").grid(row=r, column=c, sticky="w", padx=(6 if c else 0, 4), pady=3)

        def _ent(r, c, var, cs=1, width=None):
            e = tk.Entry(grid, textvariable=var, bg=BG_INPUT, fg=TEXT, insertbackground=GOLD, relief="flat", font=("Segoe UI", 9))
            if width:
                e.config(width=width)
            e.grid(row=r, column=c, columnspan=cs, sticky="ew", padx=(0, 6), pady=3, ipady=3)
            return e

        _lbl(0, 0, "Client Name:")
        _ent(0, 1, self.client_name_var)
        _lbl(0, 2, "Event Title:")
        _ent(0, 3, self.event_title_var)
        _lbl(0, 4, "Studio Name:")
        _ent(0, 5, self.studio_name_var)

        _lbl(1, 0, "URL Slug:")
        slug_ent = _ent(1, 1, self.slug_var)
        slug_ent.bind("<Key>", lambda _e: setattr(self, "_slug_auto_locked", True))
        _lbl(1, 2, "Client PIN:")
        pin_fr = tk.Frame(grid, bg=BG_PANEL)
        pin_fr.grid(row=1, column=3, sticky="ew", padx=(0, 6), pady=3)
        tk.Entry(pin_fr, textvariable=self.pin_var, width=9, bg=BG_INPUT, fg=GOLD, insertbackground=GOLD, relief="flat", font=("Segoe UI", 9, "bold"), justify="center").pack(side="left", ipady=3)
        self._btn(pin_fr, "New PIN", lambda: self.pin_var.set(storage.generate_pin()), bg="#293249", fg=GOLD, px=6, py=2, fs=7).pack(side="left", padx=4)
        _lbl(1, 4, "Target Sheets:")
        _ent(1, 5, self.target_sheets_var, width=8)

        _lbl(2, 0, "Upload Folder:")
        up_fr = tk.Frame(grid, bg=BG_PANEL)
        up_fr.grid(row=2, column=1, columnspan=5, sticky="ew", pady=3)
        tk.Entry(up_fr, textvariable=self.upload_dir_var, bg=BG_INPUT, fg=TEXT, insertbackground=GOLD, relief="flat").pack(side="left", fill="x", expand=True, ipady=3)
        self._btn(up_fr, "Browse...", lambda: self._pick_dir(self.upload_dir_var, "Select Client Photo Upload Folder"), bg="#334155", fg=TEXT, px=8, py=2, fs=7).pack(side="left", padx=(4, 2))
        self._btn(up_fr, "Open", lambda: self._open_dir(self.upload_dir_var.get()), bg="#1e293b", fg=ACCENT, px=7, py=2, fs=7).pack(side="left")

        _lbl(3, 0, "Output Sheets Dir:")
        out_fr = tk.Frame(grid, bg=BG_PANEL)
        out_fr.grid(row=3, column=1, columnspan=5, sticky="ew", pady=3)
        tk.Entry(out_fr, textvariable=self.output_dir_var, bg=BG_INPUT, fg=TEXT, insertbackground=GOLD, relief="flat").pack(side="left", fill="x", expand=True, ipady=3)
        self._btn(out_fr, "Browse...", lambda: self._pick_dir(self.output_dir_var, "Select Finished Album Sheets Folder (001.jpg, 002.jpg...)"), bg="#334155", fg=TEXT, px=8, py=2, fs=7).pack(side="left", padx=(4, 2))
        self._btn(out_fr, "Open", lambda: self._open_dir(self.output_dir_var.get()), bg="#1e293b", fg=GOLD, px=7, py=2, fs=7).pack(side="left")

        opts = tk.Frame(form, bg=BG_PANEL)
        opts.pack(fill="x", pady=(6, 0))
        tk.Label(opts, text="Current Stage:", bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 8, "bold")).pack(side="left", padx=(0, 6))
        ttk.Combobox(opts, textvariable=self.stage_var, values=storage.STAGES, state="readonly", width=20).pack(side="left", padx=(0, 14))
        tk.Checkbutton(opts, text="Allow Client Photo Upload", variable=self.allow_upload_var, bg=BG_PANEL, fg=ACCENT, selectcolor=BG_CARD, activebackground=BG_PANEL, font=("Segoe UI", 8, "bold")).pack(side="left", padx=6)
        tk.Checkbutton(opts, text="Allow Client Approval", variable=self.allow_approval_var, bg=BG_PANEL, fg="#4ade80", selectcolor=BG_CARD, activebackground=BG_PANEL, font=("Segoe UI", 8, "bold")).pack(side="left", padx=6)
        tk.Checkbutton(opts, text="Allow Screenshot", variable=self.allow_screenshot_var, bg=BG_PANEL, fg=ERR_COLOR, selectcolor=BG_CARD, activebackground=BG_PANEL, font=("Segoe UI", 8, "bold")).pack(side="left", padx=6)
        tk.Checkbutton(opts, text="Watermark", variable=self.watermark_enabled_var, bg=BG_PANEL, fg=WARN_COLOR, selectcolor=BG_CARD, activebackground=BG_PANEL, font=("Segoe UI", 8, "bold")).pack(side="left", padx=6)
        tk.Label(opts, text="WhatsApp #:", bg=BG_PANEL, fg="#4ade80", font=("Segoe UI", 8, "bold")).pack(side="left", padx=(8, 3))
        tk.Entry(opts, textvariable=self.whatsapp_var, width=14, bg=BG_INPUT, fg=TEXT, insertbackground=GOLD, relief="flat", font=("Segoe UI", 8)).pack(side="left", ipady=2)

        # 3) Built-in Flipbook Preview + Pre-Cache Generator (Left) & Corrections Inbox (Right)
        bottom_split = tk.PanedWindow(right, orient="horizontal", bg=BORDER, sashwidth=4)
        bottom_split.pack(fill="both", expand=True)

        pc_prev = tk.Frame(bottom_split, bg=BG_PANEL, padx=8, pady=8, highlightthickness=1, highlightbackground=GOLD)
        bottom_split.add(pc_prev, minsize=340)
        pph = tk.Frame(pc_prev, bg=BG_PANEL)
        pph.pack(fill="x", pady=(0, 4))
        tk.Label(pph, text="3D FLIPBOOK PREVIEW (COVER → END)", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 8, "bold")).pack(side="left")
        self.pc_gen_btn = self._btn(pph, "⚡ Generate All", self._generate_all_flipbook_previews, bg="#7c3aed", fg="#fff", px=8, py=2, fs=7)
        self.pc_gen_btn.pack(side="right")

        self.pc_prev_lbl = tk.Label(
            pc_prev, text="Select a project with Output Sheets\nto preview Cover → 01 → 02...",
            bg="#0b0d12", fg=MUTED, font=("Segoe UI", 8), height=10,
            highlightthickness=1, highlightbackground=BORDER,
        )
        self.pc_prev_lbl.pack(fill="both", expand=True, pady=(2, 4))

        pc_nav = tk.Frame(pc_prev, bg=BG_PANEL)
        pc_nav.pack(fill="x")
        self._btn(pc_nav, "◀ Prev", lambda: self._step_pc_preview(-1), bg="#293249", fg=TEXT, px=8, py=3, fs=7).pack(side="left")
        self.pc_prev_pill = tk.Label(pc_nav, text="COVER", bg=BG_INPUT, fg=GOLD, font=("Segoe UI", 8, "bold"), padx=10, pady=3)
        self.pc_prev_pill.pack(side="left", expand=True, fill="x", padx=4)
        self._btn(pc_nav, "🔍 Zoom", self._open_pc_zoom_viewer, bg="#2563eb", fg="#fff", px=7, py=3, fs=7).pack(side="left", padx=(0, 4))
        self._btn(pc_nav, "Next ▶", lambda: self._step_pc_preview(1), bg=GOLD, fg="#111318", px=8, py=3, fs=7).pack(side="right")
        self.pc_prev_lbl.bind("<Double-Button-1>", lambda _e: self._open_pc_zoom_viewer())

        self.pc_gen_prog = ttk.Progressbar(pc_prev, mode="determinate", maximum=100)
        self.pc_gen_prog.pack(fill="x", pady=(5, 0))

        inbox = tk.Frame(bottom_split, bg=BG_PANEL, padx=10, pady=8, highlightthickness=1, highlightbackground=BORDER)
        bottom_split.add(inbox, minsize=340)

        ih = tk.Frame(inbox, bg=BG_PANEL)
        ih.pack(fill="x", pady=(0, 6))
        tk.Label(ih, text="CLIENT CORRECTIONS INBOX & LIVE PROGRESS", bg=BG_PANEL, fg=GOLD, font=("Segoe UI", 9, "bold")).pack(side="left")
        self.live_stats_lbl = tk.Label(ih, text="Select a project", bg=BG_PANEL, fg=ACCENT, font=("Segoe UI", 8, "bold"))
        self.live_stats_lbl.pack(side="right")

        self.approved_banner = tk.Label(
            inbox, text="", bg="#14532d", fg="#bbf7d0", font=("Segoe UI", 8, "bold"),
            anchor="w", padx=8, pady=4,
        )

        cw = tk.Frame(inbox, bg=BG_PANEL)
        cw.pack(fill="both", expand=True)
        self.cmt_canvas = tk.Canvas(cw, bg=BG_INPUT, highlightthickness=1, highlightbackground=BORDER)
        c_vsb = ttk.Scrollbar(cw, orient="vertical", command=self.cmt_canvas.yview)
        self.cmt_inner = tk.Frame(self.cmt_canvas, bg=BG_INPUT)
        self._cmt_win = self.cmt_canvas.create_window((0, 0), window=self.cmt_inner, anchor="nw")
        self.cmt_canvas.configure(yscrollcommand=c_vsb.set)
        self.cmt_canvas.pack(side="left", fill="both", expand=True)
        c_vsb.pack(side="right", fill="y")
        self.cmt_inner.bind("<Configure>", lambda _e: self.cmt_canvas.configure(scrollregion=self.cmt_canvas.bbox("all")))
        self.cmt_canvas.bind("<Configure>", lambda e: self.cmt_canvas.itemconfigure(self._cmt_win, width=e.width))

    # ---------------- Project CRUD ----------------
    def _maybe_auto_slug(self) -> None:
        if self._editing_slug or self._slug_auto_locked:
            return
        title = self.event_title_var.get().strip() or self.client_name_var.get().strip()
        if title:
            existing = {str(p.get("slug") or "") for p in storage.list_projects()}
            self.slug_var.set(storage.generate_unique_slug(title, existing))

    def _new_project_form(self) -> None:
        self._editing_slug = ""
        self._selected_slug = ""
        self._slug_auto_locked = False
        self._pc_prev_idx = 0
        self._pc_prev_tk = None
        self.form_title_lbl.config(
            text="NEW CLIENT PROJECT  (Unsaved — Save creates a separate unique link)",
            fg="#4ade80",
        )
        self.client_name_var.set("")
        self.event_title_var.set("")
        self.studio_name_var.set(storage.DEFAULT_STUDIO_NAME)
        self.slug_var.set("")
        self.pin_var.set(storage.generate_pin())
        self.upload_dir_var.set("")
        self.output_dir_var.set("")
        self.target_sheets_var.set("24")
        self.stage_var.set("Designing")
        self.allow_upload_var.set(True)
        self.allow_approval_var.set(True)
        self.allow_screenshot_var.set(False)
        self.watermark_enabled_var.set(False)
        self.whatsapp_var.set("")
        if hasattr(self, "pc_prev_lbl"):
            self.pc_prev_lbl.config(
                image="",
                text="New project — pick Upload & Output Sheets folders\nand click Save Project.",
                fg=MUTED,
                font=("Segoe UI", 8),
            )
        if hasattr(self, "pc_prev_pill"):
            self.pc_prev_pill.config(text="NEW PROJECT")
        self._render_project_list()
        self._refresh_selected_live_stats()
        self._refresh_server_status()
        self.status_lbl.config(
            text="NEW project ready — enter Client/Event Title, pick folder, click Save Project (old projects will NOT be overwritten!).",
            fg="#4ade80",
        )

    def _load_project_into_form(self, proj: Dict[str, Any]) -> None:
        self._editing_slug = proj["slug"]
        self._selected_slug = proj["slug"]
        self._slug_auto_locked = True
        self.form_title_lbl.config(
            text=f"EDITING: {proj['event_title']}  (/c/{proj['slug']})",
            fg=GOLD,
        )
        self.client_name_var.set(proj.get("client_name", ""))
        self.event_title_var.set(proj.get("event_title", ""))
        self.studio_name_var.set(proj.get("studio_name", storage.DEFAULT_STUDIO_NAME))
        self.slug_var.set(proj["slug"])
        self.pin_var.set(proj.get("pin", "1234"))
        self.upload_dir_var.set(proj.get("upload_dir", ""))
        self.output_dir_var.set(proj.get("output_dir", ""))
        self.target_sheets_var.set(str(proj.get("target_sheets", 40)))
        self.stage_var.set(proj.get("stage", "Designing"))
        self.allow_upload_var.set(bool(proj.get("allow_upload", True)))
        self.allow_approval_var.set(bool(proj.get("allow_approval", True)))
        self.allow_screenshot_var.set(bool(proj.get("allow_screenshot", False)))
        self.watermark_enabled_var.set(bool(proj.get("watermark_enabled", False)))
        self.whatsapp_var.set(str(proj.get("whatsapp_number") or ""))
        self._refresh_selected_live_stats()
        self._refresh_server_status()
        self._render_project_list()

    def _save_form(self, force_new: bool = False) -> Optional[Dict[str, Any]]:
        title = self.event_title_var.get().strip() or self.client_name_var.get().strip()
        if not title:
            messagebox.showwarning("Client Portal", "Please enter Client Name or Event Title.", parent=self.win)
            return None
        pin = re.sub(r"\D+", "", self.pin_var.get())
        if len(pin) < 4:
            messagebox.showwarning("Client Portal", "Client PIN must be at least 4 digits.", parent=self.win)
            return None

        new_out = self.output_dir_var.get().strip()
        existing_proj = storage.get_project(self._editing_slug) if self._editing_slug else None
        is_new = force_new or not self._editing_slug or existing_proj is None

        # Smart overwrite guard: if user changed the Output Folder while editing an old project
        # (like changing puberty's folder to 12x36/JPEG), offer to save as a BRAND-NEW separate project!
        if not is_new and existing_proj is not None:
            old_out = str(existing_proj.get("output_dir") or "").strip()
            if old_out and new_out and os.path.normcase(os.path.normpath(old_out)) != os.path.normcase(os.path.normpath(new_out)):
                ans = messagebox.askyesnocancel(
                    "Save As Separate New Project?",
                    f"You are editing existing project '{existing_proj['event_title']}' (/c/{existing_proj['slug']}),\n"
                    f"but you picked a DIFFERENT Output Folder!\n\n"
                    f"• YES = Create a NEW separate project & link (Recommended — keeps old customer safe!)\n"
                    f"• NO = Overwrite existing '{existing_proj['slug']}' folder\n"
                    f"• CANCEL = Do not save",
                    parent=self.win,
                )
                if ans is None:
                    return None
                if ans is True:
                    is_new = True

        existing_slugs = {str(p.get("slug") or "") for p in storage.list_projects()}
        desired_slug = self.slug_var.get().strip() or storage.slugify(title)
        was_renamed = False
        if is_new:
            norm_desired = storage.slugify(desired_slug)
            if norm_desired.lower() in {s.lower() for s in existing_slugs}:
                desired_slug = storage.generate_unique_slug(norm_desired, existing_slugs, always_suffix=True)
                was_renamed = True
            if existing_proj and pin == str(existing_proj.get("pin") or ""):
                pin = storage.generate_pin()
            orig_arg = ""
        else:
            orig_arg = self._editing_slug

        rec = storage.save_project(
            {
                "client_name": self.client_name_var.get().strip() or title,
                "event_title": title,
                "studio_name": self.studio_name_var.get().strip() or storage.DEFAULT_STUDIO_NAME,
                "slug": desired_slug,
                "pin": pin,
                "upload_dir": self.upload_dir_var.get().strip(),
                "output_dir": new_out,
                "target_sheets": self.target_sheets_var.get().strip() or "40",
                "stage": self.stage_var.get(),
                "allow_upload": bool(self.allow_upload_var.get()),
                "allow_approval": bool(self.allow_approval_var.get()),
                "allow_screenshot": bool(self.allow_screenshot_var.get()),
                "watermark_enabled": bool(self.watermark_enabled_var.get()),
                "whatsapp_number": self.whatsapp_var.get().strip(),
            },
            original_slug=orig_arg,
        )
        self._projects = storage.list_projects()
        self._load_project_into_form(rec)
        if was_renamed or is_new:
            self.status_lbl.config(
                text=f"✔ Created SEPARATE project '{rec['event_title']}'  •  /c/{rec['slug']}  •  NEW PIN: {rec['pin']}  (Old projects untouched!)",
                fg=OK_COLOR,
            )
        else:
            self.status_lbl.config(
                text=f"✔ Saved project '{rec['event_title']}'  •  /c/{rec['slug']}  •  PIN: {rec['pin']}",
                fg=OK_COLOR,
            )
        return rec

    def _delete_selected_project(self) -> None:
        if not self._selected_slug:
            return
        if not messagebox.askyesno("Delete Project", f"Remove client portal config '{self._selected_slug}'?\n(Original photos & sheets on disk will NOT be deleted.)", parent=self.win):
            return
        storage.delete_project(self._selected_slug)
        self._selected_slug = ""
        self._editing_slug = ""
        self._reload_projects(select_first=True)

    def _reload_projects(self, select_first: bool = False, keep_sel: bool = False) -> None:
        self._projects = storage.list_projects()
        if keep_sel and self._selected_slug:
            found = storage.get_project(self._selected_slug)
            if found:
                self._refresh_selected_live_stats()
        elif select_first and self._projects:
            self._load_project_into_form(self._projects[0])
            return
        self._render_project_list()
        self._refresh_selected_live_stats()

    def _render_project_list(self) -> None:
        for w in self.proj_inner.winfo_children():
            w.destroy()
        if not self._projects:
            tk.Label(self.proj_inner, text="No client projects yet.\nClick '+ New' to create one.", bg=BG_PANEL, fg=MUTED, font=("Segoe UI", 8), pady=24).pack(fill="x")
            return
        for proj in self._projects:
            sel = proj["slug"] == self._selected_slug
            bg = "#25304a" if sel else BG_CARD
            card = tk.Frame(
                self.proj_inner, bg=bg, padx=8, pady=7,
                highlightthickness=2 if sel else 1,
                highlightbackground=GOLD if sel else BORDER,
                cursor="hand2",
            )
            card.pack(fill="x", pady=3)
            sheets_n = len(storage.scan_output_sheets(proj.get("output_dir") or ""))
            target_n = int(proj.get("target_sheets") or 40)
            pending_n = sum(1 for c in (proj.get("comments") or []) if not c.get("resolved"))
            t1 = tk.Label(card, text=f"{proj['event_title']}  (/{proj['slug']})", bg=bg, fg=GOLD if sel else TEXT, font=("Segoe UI", 9, "bold"), anchor="w")
            t1.pack(fill="x")
            meta = f"{sheets_n}/{target_n} sheets • PIN {proj['pin']}"
            if proj.get("local_closed"):
                meta += " • LOCAL STOPPED"
            if proj.get("cloud_published"):
                meta += " • ☁ 24/7"
            if proj.get("approved"):
                meta += " • APPROVED"
            elif pending_n:
                meta += f" • {pending_n} pending"
            t2_fg = ERR_COLOR if proj.get("local_closed") else ("#86efac" if proj.get("approved") else (WARN_COLOR if pending_n else MUTED))
            t2 = tk.Label(card, text=meta, bg=bg, fg=t2_fg, font=("Segoe UI", 7), anchor="w")
            t2.pack(fill="x", pady=(2, 0))
            for widget in (card, t1, t2):
                widget.bind("<Button-1>", lambda _e, p=proj: self._load_project_into_form(p))

    def _refresh_selected_live_stats(self) -> None:
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        for w in self.cmt_inner.winfo_children():
            w.destroy()
        if not proj:
            self.live_stats_lbl.config(text="Select a project")
            self.approved_banner.pack_forget()
            return

        sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
        target = max(1, int(proj.get("target_sheets") or 40))
        pct = min(100, int(round((len(sheets) / target) * 100)))
        uploads_n = storage.count_uploaded_photos(proj.get("upload_dir") or "")
        comments = proj.get("comments") or []
        pending_n = sum(1 for c in comments if not c.get("resolved"))
        self.live_stats_lbl.config(
            text=f"{len(sheets)} / {target} Sheets ({pct}%)   •   {uploads_n} Client Upload(s)   •   {pending_n} Pending Correction(s)",
            fg=OK_COLOR if proj.get("approved") else ACCENT,
        )
        self._paint_pc_preview(proj, sheets)

        if proj.get("approved"):
            note = f" — \"{proj['approved_note']}\"" if proj.get("approved_note") else ""
            self.approved_banner.config(text=f"✔ CLIENT APPROVED FOR PRINT on {proj.get('approved_at', '')}{note}")
            self.approved_banner.pack(fill="x", pady=(0, 6), before=self.cmt_canvas.master)
        else:
            self.approved_banner.pack_forget()

        if not comments:
            tk.Label(self.cmt_inner, text="No client correction comments yet.", bg=BG_INPUT, fg=MUTED, font=("Segoe UI", 8), pady=18).pack(fill="x")
            return

        for c in reversed(comments):
            resolved = bool(c.get("resolved"))
            row_bg = "#13261d" if resolved else BG_CARD
            card = tk.Frame(self.cmt_inner, bg=row_bg, padx=8, pady=6, highlightthickness=1, highlightbackground=OK_COLOR if resolved else BORDER)
            card.pack(fill="x", padx=4, pady=3)
            top = tk.Frame(card, bg=row_bg)
            top.pack(fill="x")
            tk.Label(top, text=str(c.get("sheet_label") or "General"), bg=row_bg, fg=GOLD, font=("Segoe UI", 8, "bold")).pack(side="left")
            tk.Label(top, text=f"  {c.get('created_at', '')}", bg=row_bg, fg=MUTED, font=("Segoe UI", 7)).pack(side="left")

            res_var = tk.BooleanVar(value=resolved)
            def _toggle(slug=proj["slug"], cid=c["id"], var=res_var):
                storage.set_comment_resolved(slug, cid, bool(var.get()))
                self._reload_projects(keep_sel=True)
            tk.Checkbutton(
                top, text="Mark Resolved", variable=res_var, command=_toggle,
                bg=row_bg, fg="#86efac" if resolved else TEXT, selectcolor=BG_INPUT,
                activebackground=row_bg, font=("Segoe UI", 7, "bold"),
            ).pack(side="right", padx=(6, 0))
            self._btn(
                top, "Open JPG",
                lambda p=proj, lbl=c.get("sheet_label", ""): self._open_sheet_by_label(p, lbl),
                bg="#253048", fg=ACCENT, px=6, py=1, fs=7,
            ).pack(side="right", padx=(2, 0))
            self._btn(
                top, "Open PSD (PS)",
                lambda p=proj, lbl=c.get("sheet_label", ""): self._open_sheet_psd_in_ps(p, lbl),
                bg="#1d4ed8", fg="#fff", px=7, py=1, fs=7,
            ).pack(side="right", padx=(2, 0))
            atts = c.get("attachments") or []
            if atts:
                self._btn(
                    top, f"📎 Photos ({len(atts)})",
                    lambda p=proj, lbl=c.get("sheet_label", ""): self._open_correction_photos_dir(p, lbl),
                    bg="#7c3aed", fg="#fff", px=6, py=1, fs=7,
                ).pack(side="right", padx=(2, 0))
            vnotes = c.get("voice_notes") or []
            if vnotes:
                first_vn = vnotes[0]
                v_fn = first_vn.get("filename") if isinstance(first_vn, dict) else str(first_vn)
                v_dur = first_vn.get("duration", 0) if isinstance(first_vn, dict) else 0
                v_key = f"{c.get('id')}|{v_fn}"
                is_playing = (self._playing_voice_key == v_key)
                self._btn(
                    top,
                    "■ Stop" if is_playing else f"▶ Voice ({storage.format_duration(v_dur)})",
                    lambda p=proj, lbl=c.get("sheet_label", ""), fn=v_fn, dur=v_dur, key=v_key: self._play_voice_note(p, lbl, fn, dur, key),
                    bg="#dc2626" if is_playing else "#0284c7", fg="#fff", px=7, py=1, fs=7,
                ).pack(side="right", padx=(2, 0))

            tk.Label(card, text=str(c.get("text") or ""), bg=row_bg, fg=TEXT, font=("Segoe UI", 9), anchor="w", justify="left", wraplength=660).pack(fill="x", pady=(3, 0))
            if vnotes:
                vrow = tk.Frame(card, bg=row_bg)
                vrow.pack(fill="x", pady=(3, 0))
                for idx_v, vn in enumerate(vnotes, start=1):
                    v_fn = vn.get("filename") if isinstance(vn, dict) else str(vn)
                    v_dur = vn.get("duration", 0) if isinstance(vn, dict) else 0
                    v_key = f"{c.get('id')}|{v_fn}"
                    is_playing = (self._playing_voice_key == v_key)
                    self._btn(
                        vrow,
                        f"■ Stop Voice #{idx_v}" if is_playing else f"🎙 Play Voice #{idx_v} ({storage.format_duration(v_dur)})",
                        lambda p=proj, lbl=c.get("sheet_label", ""), fn=v_fn, dur=v_dur, key=v_key: self._play_voice_note(p, lbl, fn, dur, key),
                        bg="#b91c1c" if is_playing else "#0369a1", fg="#fff", px=7, py=2, fs=7,
                    ).pack(side="left", padx=(0, 4))
                self._btn(
                    vrow, "Open Folder",
                    lambda p=proj, lbl=c.get("sheet_label", ""): self._open_correction_photos_dir(p, lbl),
                    bg="#253048", fg="#7dd3fc", px=6, py=2, fs=7,
                ).pack(side="left", padx=(2, 0))
            if atts:
                tk.Label(card, text="Replacement Photos: " + ", ".join(str(a) for a in atts), bg=row_bg, fg="#c4b5fd", font=("Segoe UI", 7, "bold"), anchor="w").pack(fill="x", pady=(2, 0))

    def _open_sheet_psd_in_ps(self, proj: Dict[str, Any], label: str) -> None:
        psd_path, _jpg_path = storage.find_sheet_psd_and_jpg(proj, label)
        if not psd_path or not os.path.isfile(psd_path):
            messagebox.showinfo(
                "PSD Not Found",
                f"Matching editable PSD not found for '{label}'.\nChecked Output Folder, PSD/ subfolder, and parent folder.",
                parent=self.win,
            )
            return
        try:
            import subprocess
            ps_exe = ""
            try:
                import album_desktop as _ad
                if hasattr(_ad, "find_photoshop_exe"):
                    ps_exe = _ad.find_photoshop_exe()
            except Exception:
                ps_exe = ""
            if ps_exe and os.path.isfile(ps_exe):
                subprocess.Popen([ps_exe, psd_path], close_fds=True)
            else:
                os.startfile(psd_path)  # type: ignore[attr-defined]
            self.status_lbl.config(text=f"✔ Opening in Photoshop: {os.path.basename(psd_path)}", fg=OK_COLOR)
        except Exception as exc:
            messagebox.showerror("Photoshop Open Error", f"Could not open PSD:\n{exc}", parent=self.win)

    def _stop_voice_playback(self) -> None:
        self._playing_voice_key = ""
        if self._playing_voice_timer:
            try:
                self.win.after_cancel(self._playing_voice_timer)
            except Exception:
                pass
            self._playing_voice_timer = None
        try:
            import winsound
            winsound.PlaySound(None, winsound.SND_PURGE)
        except Exception:
            pass

    def _play_voice_note(self, proj: Dict[str, Any], label: str, filename: str, duration: int, key: str) -> None:
        if self._playing_voice_key == key:
            self._stop_voice_playback()
            self._refresh_selected_live_stats()
            self.status_lbl.config(text="Voice playback stopped.", fg=MUTED)
            return

        vpath = storage.resolve_safe_voice_file(proj, label, filename)
        if not vpath or not os.path.isfile(vpath):
            messagebox.showinfo("Voice Note Not Found", f"Voice file not found:\n{filename}", parent=self.win)
            return

        self._stop_voice_playback()
        wav_path = vpath if vpath.lower().endswith(".wav") else ""
        if not wav_path:
            try:
                import hashlib
                import subprocess
                from . import flipbook_video
                ff = flipbook_video.find_ffmpeg()
                if ff:
                    cache_dir = os.path.join(storage.CACHE_DIR, "voice_wav")
                    os.makedirs(cache_dir, exist_ok=True)
                    st = os.stat(vpath)
                    h = hashlib.sha1(f"{vpath}|{st.st_size}|{int(st.st_mtime)}".encode("utf-8")).hexdigest()[:20]
                    cand_wav = os.path.join(cache_dir, f"vn_{h}.wav")
                    if not os.path.isfile(cand_wav):
                        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
                        r = subprocess.run(
                            [ff, "-y", "-i", vpath, "-ar", "24000", "-ac", "1", cand_wav],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            timeout=20, creationflags=flags,
                        )
                        if r.returncode == 0 and os.path.isfile(cand_wav):
                            wav_path = cand_wav
                    else:
                        wav_path = cand_wav
            except Exception:
                wav_path = ""

        if wav_path and os.path.isfile(wav_path):
            try:
                import winsound
                winsound.PlaySound(wav_path, winsound.SND_FILENAME | winsound.SND_ASYNC)
                self._playing_voice_key = key
                self._refresh_selected_live_stats()
                dur_ms = max(2500, (int(duration or 0) + 2) * 1000)
                if not duration:
                    try:
                        import wave
                        with wave.open(wav_path, "rb") as wf:
                            dur_ms = max(1500, int((wf.getnframes() / float(wf.getframerate() or 1)) * 1000) + 400)
                    except Exception:
                        pass
                self._playing_voice_timer = self.win.after(
                    dur_ms,
                    lambda k=key: (
                        self._stop_voice_playback(),
                        self._refresh_selected_live_stats(),
                    ) if self._playing_voice_key == k else None,
                )
                self.status_lbl.config(text=f"🔊 Playing voice correction ({label}): {filename}", fg=ACCENT)
                return
            except Exception:
                pass

        # Fallback: Windows default media player
        try:
            os.startfile(vpath)  # type: ignore[attr-defined]
            self.status_lbl.config(text=f"🔊 Opened voice note in player: {filename}", fg=ACCENT)
        except Exception as exc:
            messagebox.showerror("Audio Play Error", f"Could not play voice message:\n{exc}", parent=self.win)

    def _open_correction_photos_dir(self, proj: Dict[str, Any], label: str) -> None:
        d = storage.correction_upload_dir(proj, label)
        if d and os.path.isdir(d):
            try:
                os.startfile(d)  # type: ignore[attr-defined]
            except Exception:
                pass
        else:
            messagebox.showinfo("Replacement Photos", f"No uploaded folder found yet:\n{d}", parent=self.win)

    def _open_sheet_by_label(self, proj: Dict[str, Any], label: str) -> None:
        _psd, target = storage.find_sheet_psd_and_jpg(proj, label)
        if target and os.path.isfile(target):
            try:
                os.startfile(target)  # type: ignore[attr-defined]
            except Exception:
                pass
        else:
            messagebox.showinfo("Open JPG", f"JPEG sheet not found for '{label}'.", parent=self.win)

    # ---------------- Server & Cloudflare Tunnel ----------------
    def _on_server_event(self, event: str, slug: str) -> None:
        def _notify():
            self._reload_projects(keep_sel=True)
            labels = {
                "upload": "📥 New client photo uploaded",
                "voice": "🎙 New client voice message uploaded",
                "comment": "💬 New client correction comment",
                "voice_comment": "🎙 New client VOICE correction received!",
                "approve": "✔ Client APPROVED album for print!",
            }
            self.status_lbl.config(text=f"{labels.get(event, event)} ({slug})", fg=OK_COLOR if event == "approve" else GOLD)
        self._ui_post(_notify)

    def _toggle_server(self) -> None:
        if _SERVER.is_running():
            _TUNNEL.stop()
            _SERVER.stop()
            self.status_lbl.config(text="Portal server stopped.", fg=MUTED)
        else:
            try:
                port = max(1024, min(65535, int(self.port_var.get().strip() or "8780")))
            except ValueError:
                port = 8780
            try:
                live_port = _SERVER.start(port=port, host="0.0.0.0", on_event=self._on_server_event)
                self.port_var.set(str(live_port))
                storage.update_settings(port=live_port)
                self.status_lbl.config(text=f"✔ Client Portal server LIVE on port {live_port}.", fg=OK_COLOR)
            except Exception as exc:
                messagebox.showerror("Server Error", f"Could not start portal server:\n{exc}", parent=self.win)
        self._refresh_server_status()

    def _toggle_tunnel(self) -> None:
        if _TUNNEL.is_running():
            _TUNNEL.stop()
            self._refresh_server_status()
            return
        if not _SERVER.is_running():
            self._toggle_server()
            if not _SERVER.is_running():
                return

        def _on_upd(status: str, msg: str):
            def _apply():
                if status == "running":
                    storage.update_settings(last_tunnel_url=msg)
                    self.status_lbl.config(text=f"✔ Public Cloudflare URL LIVE: {msg}", fg=OK_COLOR)
                elif status == "missing":
                    self.status_lbl.config(text=f"cloudflared not installed: {msg}", fg=WARN_COLOR)
                elif status == "error":
                    self.status_lbl.config(text=f"Tunnel error: {msg}", fg=ERR_COLOR)
                else:
                    self.status_lbl.config(text=msg, fg=MUTED)
                self._refresh_server_status()
            self._ui_post(_apply)

        _TUNNEL.start(_SERVER.port, on_update=_on_upd)
        self._refresh_server_status()

    def _best_base_url(self) -> str:
        if _TUNNEL.url:
            return _TUNNEL.url
        ts = tunnel.get_tailscale_ip()
        port = _SERVER.port if _SERVER.is_running() else int(self.port_var.get().strip() or "8780")
        if ts:
            return f"http://{ts}:{port}"
        return f"http://{tunnel.get_lan_ip()}:{port}"

    def _open_pc_zoom_viewer(self) -> None:
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        if not proj:
            return
        sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
        if not sheets:
            messagebox.showinfo("Full Zoom", "No sheets found in Output Sheets Folder yet.", parent=self.win)
            return
        idx = max(0, min(len(sheets) - 1, (self._pc_prev_idx - 1) if self._pc_prev_idx >= 1 else 0))
        open_zoom_viewer(self.win, [s["path"] for s in sheets], start_idx=idx, title=proj.get("event_title") or "Album Zoom Viewer")

    def _step_pc_preview(self, delta: int) -> None:
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        if not proj:
            return
        sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
        cover_info = storage.find_cover_sheet(proj.get("output_dir") or "")
        max_pos = len(sheets) + (1 if cover_info else 0)
        self._pc_prev_idx = max(0, min(max_pos, self._pc_prev_idx + delta))
        self._paint_pc_preview(proj, sheets)

    def _paint_pc_preview(self, proj: Dict[str, Any], sheets: List[Dict[str, Any]]) -> None:
        if not hasattr(self, "pc_prev_lbl"):
            return
        n = len(sheets)
        cover_info = storage.find_cover_sheet(proj.get("output_dir") or "")
        max_pos = n + (1 if cover_info else 0)
        if self._pc_prev_idx > max_pos:
            self._pc_prev_idx = max_pos
        if self._pc_prev_idx <= 0 or (cover_info and self._pc_prev_idx == n + 1):
            is_back = bool(cover_info and self._pc_prev_idx == n + 1)
            if cover_info:
                side = "back" if is_back else "front"
                self.pc_prev_pill.config(
                    text=("BACK PAD (LEFT 12×18)" if is_back else f"FRONT PAD (RIGHT 12×18) • {n} sheets")
                )
                cov_p = watermark.render_cover_half_preview(
                    cover_info["path"], side,
                    proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME,
                    enabled=bool(proj.get("watermark_enabled", False)),
                    max_width=900,
                )
                if cov_p and os.path.isfile(cov_p):
                    try:
                        from PIL import ImageDraw
                        with Image.open(cov_p) as im:
                            im = ImageOps.exif_transpose(im).convert("RGB")
                            im.thumbnail((340, 200), Image.Resampling.LANCZOS)
                            # Composite mini hardbound album pad frame for instant visual preview
                            pw, ph = im.size
                            pad = Image.new("RGB", (pw + 34, ph + 20), (11, 13, 18))
                            dr = ImageDraw.Draw(pad)
                            if not is_back:
                                # Stacked ivory page edges on right + spine groove on left
                                for off, col in ((10, (190, 178, 150)), (7, (232, 224, 204)), (4, (170, 158, 132)), (2, (238, 232, 214))):
                                    dr.rectangle([20 + off, 6 + off, pw + 22 + off, ph + 12 + off], fill=col)
                                dr.rectangle([4, 4, pw + 22, ph + 12], fill=(32, 26, 20), outline=(145, 118, 52), width=1)
                                dr.rectangle([4, 4, 18, ph + 12], fill=(18, 15, 12))
                                dr.line([(16, 4), (16, ph + 12)], fill=(95, 76, 36), width=1)
                                pad.paste(im, (19, 8))
                            else:
                                for off, col in ((10, (190, 178, 150)), (7, (232, 224, 204)), (4, (170, 158, 132)), (2, (238, 232, 214))):
                                    dr.rectangle([12 - off, 6 + off, pw + 14 - off, ph + 12 + off], fill=col)
                                dr.rectangle([12, 4, pw + 30, ph + 12], fill=(32, 26, 20), outline=(145, 118, 52), width=1)
                                dr.rectangle([pw + 16, 4, pw + 30, ph + 12], fill=(18, 15, 12))
                                dr.line([(pw + 17, 4), (pw + 17, ph + 12)], fill=(95, 76, 36), width=1)
                                pad.paste(im, (15, 8))
                            self._pc_prev_tk = ImageTk.PhotoImage(pad)
                        self.pc_prev_lbl.config(image=self._pc_prev_tk, text="")
                        return
                    except Exception:
                        pass
            self._pc_prev_tk = None
            self.pc_prev_pill.config(text=f"COVER  (Total: {n} sheets)")
            self.pc_prev_lbl.config(
                image="",
                text=f"{proj.get('studio_name', '')}\n\n{proj.get('event_title', '')}\n\n"
                     + (f"{n} Sheets Ready • Click 'Next ▶' to flip" if n else "No sheets yet in Output Folder"),
                fg=GOLD, font=("Segoe UI", 9, "bold"),
            )
            return
        sh = sheets[self._pc_prev_idx - 1]
        self.pc_prev_pill.config(text=f"{sh['label']}  ({self._pc_prev_idx}/{n})")
        wm_p = watermark.render_watermarked_preview(
            sh["path"],
            proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME,
            enabled=bool(proj.get("watermark_enabled", False)),
        )
        if wm_p and os.path.isfile(wm_p):
            try:
                with Image.open(wm_p) as im:
                    im = ImageOps.exif_transpose(im).convert("RGB")
                    im.thumbnail((420, 210), Image.Resampling.LANCZOS)
                    self._pc_prev_tk = ImageTk.PhotoImage(im)
                self.pc_prev_lbl.config(image=self._pc_prev_tk, text="")
                return
            except Exception:
                pass
        self._pc_prev_tk = None
        self.pc_prev_lbl.config(image="", text=f"Preview unavailable: {sh['filename']}", fg=MUTED)

    def _generate_all_flipbook_previews(self) -> None:
        if self._generating:
            return
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        if not proj:
            messagebox.showwarning("Generate Flipbook", "Select or save a client project first.", parent=self.win)
            return
        sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
        if not sheets:
            messagebox.showinfo("Generate Flipbook", "No .jpg/.jpeg sheets found in Output Sheets Folder yet.", parent=self.win)
            return
        self._generating = True
        self.pc_gen_btn.config(state="disabled")
        self.pc_gen_prog.config(value=0, maximum=len(sheets))
        studio = proj.get("studio_name") or storage.DEFAULT_STUDIO_NAME
        wm_on = bool(proj.get("watermark_enabled", False))

        import threading
        def _worker():
            done = 0
            try:
                for idx, sh in enumerate(sheets, start=1):
                    watermark.render_watermarked_preview(sh["path"], studio, enabled=wm_on)
                    done = idx
                    self._ui_post(lambda v=idx, t=len(sheets): (
                        self.pc_gen_prog.configure(value=v),
                        self.status_lbl.config(text=f"Generating 3D Flipbook previews: {v}/{t}...", fg=GOLD),
                    ))
            finally:
                def _fin():
                    self._generating = False
                    self.pc_gen_btn.config(state="normal")
                    self._pc_prev_idx = 0
                    self._paint_pc_preview(proj, sheets)
                    self.status_lbl.config(text=f"✔ Generated & cached all {done} sheet(s) for instant 3D Flipbook!", fg=OK_COLOR)
                self._ui_post(_fin)

        threading.Thread(target=_worker, daemon=True).start()

    def _ensure_project_saved_and_live_url(self, require_public: bool = True) -> Optional[Tuple[Dict[str, Any], str]]:
        """Prefer Permanent 24/7 Cloud URL when published; else auto-start local server + Cloudflare tunnel."""
        saved = self._save_form() if (self._editing_slug or self.event_title_var.get().strip() or self.client_name_var.get().strip()) else None
        if saved is None and (self._editing_slug or self.event_title_var.get().strip() or self.client_name_var.get().strip()):
            return None
        proj = saved or (storage.get_project(self._selected_slug) if self._selected_slug else None)
        if not proj:
            messagebox.showwarning("Client Portal", "முதல்ல Event Title / Client Name கொடுத்து Save Project பண்ணுங்க.", parent=self.win)
            return None

        # Always prefer permanent 24/7 cloud link when live!
        if proj.get("cloud_published") and proj.get("cloud_url"):
            return proj, str(proj["cloud_url"])

        if not _SERVER.is_running():
            self._toggle_server()
            if not _SERVER.is_running():
                return None

        if require_public and tunnel.find_cloudflared() and not _TUNNEL.url:
            if not _TUNNEL.is_running():
                self._toggle_tunnel()
            # Wait cleanly up to 15s (keeping UI responsive) for https://*.trycloudflare.com
            self.status_lbl.config(text="Generating clickable public HTTPS link (Cloudflare)...", fg=GOLD)
            self.win.update()
            import time
            deadline = time.monotonic() + 15.0
            while time.monotonic() < deadline and not _TUNNEL.url and _TUNNEL.is_running():
                try:
                    self.win.update()
                except Exception:
                    break
                time.sleep(0.15)
            self._refresh_server_status()

        base = self._best_base_url().rstrip("/")
        full_url = f"{base}/c/{proj['slug']}"
        return proj, full_url

    def _publish_cloud_album(self) -> None:
        if self._cloud_busy:
            return
        if not cloud_publisher.is_cloud_configured():
            messagebox.showwarning(
                "Cloud Setup Required",
                "GitHub Pages config கிடைக்கல.\nAR Photo Frame > GitHub Settings-ல் Username / Repo / PAT சேமிக்கவும்.",
                parent=self.win,
            )
            return
        # Always save the current form first (if user is on '+ New', creates a BRAND-NEW slug!)
        proj = self._save_form()
        if not proj:
            return
        studio_wa = self.studio_wa_var.get().strip()
        storage.update_settings(studio_whatsapp=studio_wa)

        sheets = storage.scan_output_sheets(proj.get("output_dir") or "")
        if not sheets:
            messagebox.showinfo("Publish Cloud", "Output Sheets Folder-ல் .jpg sheets எதுவும் இல்ல.", parent=self.win)
            return

        self._cloud_busy = True
        self.cloud_pub_btn.config(state="disabled")
        self.cloud_close_btn.config(state="disabled")
        self.pc_gen_prog.config(value=0, maximum=len(sheets) + 1)
        self.cloud_badge_lbl.config(text="☁ UPLOADING TO CLOUD...", fg=GOLD)

        import threading
        def _worker():
            try:
                pub = cloud_publisher.GitHubAlbumPublisher()
                res = pub.publish_album(
                    proj,
                    studio_whatsapp=studio_wa,
                    on_progress=lambda cur, tot, msg: self._ui_post(lambda c=cur, t=tot, m=msg: (
                        self.pc_gen_prog.configure(value=c, maximum=max(1, t)),
                        self.status_lbl.config(text=f"☁ {m}", fg=GOLD),
                    )),
                )
            except Exception as exc:
                res = {"ok": False, "error": str(exc)}

            def _done():
                self._cloud_busy = False
                self.cloud_pub_btn.config(state="normal")
                self._refresh_server_status()
                self._reload_projects(keep_sel=True)
                if res.get("ok"):
                    url = res["cloud_url"]
                    self.win.clipboard_clear()
                    self.win.clipboard_append(url)
                    self.status_lbl.config(
                        text=f"✔ PERMANENT 24/7 LINK LIVE & COPIED: {url}  ({res['uploaded']} uploaded, {res['skipped']} unchanged)",
                        fg=OK_COLOR,
                    )
                    messagebox.showinfo(
                        "24/7 Cloud Link Live!",
                        f"உங்கள் 3D Flipbook இப்போது Cloud-ல் எப்போதும் LIVE!\n\n"
                        f"PC ஆஃப் ஆனாலும் கஸ்டமர் எப்ப வேணாலும் ஓபன் பண்ணி பார்க்கலாம்.\n"
                        f"'Close Cloud Link' கொடுத்தா மட்டும் தான் மூடும்.\n\n"
                        f"Link (Copied!):\n{url}\nPIN: {proj['pin']}\n\n"
                        f"(முதல் முறை GitHub Pages update ஆக 30–60 விநாடிகள் ஆகலாம்.)",
                        parent=self.win,
                    )
                else:
                    self.status_lbl.config(text=f"Cloud publish failed: {res.get('error', '')}", fg=ERR_COLOR)
                    messagebox.showerror("Cloud Publish Error", str(res.get("error", "Unknown error")), parent=self.win)
            self._ui_post(_done)

        threading.Thread(target=_worker, daemon=True).start()

    def _close_cloud_album(self) -> None:
        if self._cloud_busy:
            return
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        if not proj or not proj.get("cloud_published"):
            messagebox.showinfo("Close Cloud Link", "இந்த project இப்போது cloud-ல் live ஆக இல்லை.", parent=self.win)
            return
        if not messagebox.askyesno(
            "Close Permanent Cloud Link?",
            f"'{proj['event_title']}' cloud லிங்கை மூடலாமா?\n\n"
            "• Cloud-ல் உள்ள எல்லா sheet போட்டோக்களும் உடனே நீக்கப்படும்.\n"
            "• கஸ்டமர் லிங்கைத் திறந்தால் 'Album Preview Closed by Studio' என்று மட்டுமே காட்டும்.\n"
            "• தேவைப்பட்டால் எப்போதும் மீண்டும் Publish பண்ணலாம்.",
            parent=self.win,
        ):
            return

        self._cloud_busy = True
        self.cloud_pub_btn.config(state="disabled")
        self.cloud_close_btn.config(state="disabled")
        self.cloud_badge_lbl.config(text="☁ CLOSING CLOUD LINK...", fg=WARN_COLOR)

        import threading
        def _worker():
            try:
                pub = cloud_publisher.GitHubAlbumPublisher()
                res = pub.close_album(
                    proj,
                    on_progress=lambda msg: self._ui_post(lambda m=msg: self.status_lbl.config(text=f"🔒 {m}", fg=WARN_COLOR)),
                )
            except Exception as exc:
                res = {"ok": False, "error": str(exc)}

            def _done():
                self._cloud_busy = False
                self.cloud_pub_btn.config(state="normal")
                self._refresh_server_status()
                self._reload_projects(keep_sel=True)
                if res.get("ok"):
                    self.status_lbl.config(
                        text=f"🔒 Cloud link CLOSED ({res.get('removed_sheets', 0)} sheet(s) removed). Only reopened if you Publish again.",
                        fg=OK_COLOR,
                    )
                else:
                    self.status_lbl.config(text=f"Close failed: {res.get('error', '')}", fg=ERR_COLOR)
                    messagebox.showerror("Close Cloud Error", str(res.get("error", "Unknown error")), parent=self.win)
            self._ui_post(_done)

        threading.Thread(target=_worker, daemon=True).start()

    def _open_cloud_url(self) -> None:
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        url = (proj.get("cloud_url") if proj else "") or ""
        if proj and proj.get("cloud_published") and url:
            webbrowser.open(url)
        else:
            messagebox.showinfo("Open Cloud", "முதல்ல '☁ Publish Permanent Link (24/7)' கிளிக் பண்ணுங்க.", parent=self.win)

    def _copy_active_url(self) -> None:
        res = self._ensure_project_saved_and_live_url(require_public=True)
        if not res:
            return
        proj, url = res
        self.active_url_var.set(url)
        self.win.clipboard_clear()
        self.win.clipboard_append(url)
        try:
            self.url_entry.select_range(0, "end")
        except Exception:
            pass
        if url.startswith("https://"):
            self.status_lbl.config(text=f"✔ Copied Public HTTPS Link (works on ALL mobiles!): {url}", fg=OK_COLOR)
        else:
            self.status_lbl.config(
                text=f"⚠ Copied local IP link (same Wi-Fi/Tailscale only): {url} — Install cloudflared for mobile data link.",
                fg=WARN_COLOR,
            )

    def _toggle_local_link_active(self) -> None:
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        if not proj:
            messagebox.showinfo("Local Link", "முதல்ல இடது பக்கத்தில் ஒரு project-ஐ select பண்ணுங்க.", parent=self.win)
            return
        currently_closed = bool(proj.get("local_closed", False))
        new_active = currently_closed
        updated = storage.set_project_local_active(proj["slug"], active=new_active)
        if not updated:
            return
        self._reload_projects(keep_sel=True)
        self._refresh_server_status()
        if new_active:
            self.status_lbl.config(text=f"▶ Local/Normal link RE-OPENED for '/c/{proj['slug']}' (other projects unchanged).", fg=OK_COLOR)
        else:
            self.status_lbl.config(text=f"⏸ Local/Normal link STOPPED for '/c/{proj['slug']}' — only this client sees 'Preview Closed'.", fg=WARN_COLOR)

    def _refresh_server_status(self) -> None:
        running = _SERVER.is_running()
        port = _SERVER.port if running else int(re.sub(r"\D+", "", self.port_var.get()) or "8780")
        slug = self._selected_slug or ""
        proj = storage.get_project(slug) if slug else None
        cloud_live = bool(proj and proj.get("cloud_published") and proj.get("cloud_url"))
        if hasattr(self, "local_toggle_btn"):
            if not proj:
                self.local_toggle_btn.config(text="⏸ Stop Local Link", bg="#334155", fg=MUTED, state="disabled")
            elif proj.get("local_closed"):
                self.local_toggle_btn.config(text="▶ Re-open Local Link", bg="#15803d", fg="#fff", state="normal")
            else:
                self.local_toggle_btn.config(text="⏸ Stop Local Link", bg="#334155", fg=WARN_COLOR, state="normal")
        if hasattr(self, "cloud_badge_lbl") and not self._cloud_busy:
            if not proj:
                self.cloud_badge_lbl.config(text="☁ 24/7 CLOUD: NEW PROJECT (Save first)", fg=MUTED)
                self.cloud_pub_btn.config(text="☁ Publish Permanent Link (24/7)", bg="#7c3aed")
                self.cloud_close_btn.config(state="disabled")
            elif cloud_live:
                self.cloud_badge_lbl.config(text="☁ 24/7 CLOUD: LIVE (PC Off OK!)", fg=OK_COLOR)
                self.cloud_pub_btn.config(text="↻ Update Cloud Sheets", bg="#0284c7")
                self.cloud_close_btn.config(state="normal")
            else:
                if proj.get("cloud_closed_at"):
                    self.cloud_badge_lbl.config(text="🔒 CLOUD: CLOSED BY STUDIO", fg=WARN_COLOR)
                elif cloud_publisher.is_cloud_configured():
                    self.cloud_badge_lbl.config(text="☁ 24/7 CLOUD: READY TO PUBLISH", fg=ACCENT)
                else:
                    self.cloud_badge_lbl.config(text="☁ 24/7 CLOUD: SETUP GITHUB", fg=MUTED)
                self.cloud_pub_btn.config(text="☁ Publish Permanent Link (24/7)", bg="#7c3aed")
                self.cloud_close_btn.config(state="disabled")

        if running:
            self.hdr_status_lbl.config(text=f"Server: LIVE :{port}", fg=OK_COLOR)
            self.srv_toggle_btn.config(text="■ Stop Server", bg="#b91c1c")
            if cloud_live:
                self.active_url_var.set(str(proj["cloud_url"]))
                self.url_entry.config(fg=OK_COLOR)
            elif slug:
                base = self._best_base_url()
                self.active_url_var.set(f"{base}/c/{slug}")
                self.url_entry.config(fg=ERR_COLOR if (proj and proj.get("local_closed")) else (OK_COLOR if _TUNNEL.url else ACCENT))
            else:
                self.active_url_var.set("(NEW project — enter Title & click Save Project)")
                self.url_entry.config(fg="#4ade80")
        else:
            self.hdr_status_lbl.config(text="Server: STOPPED", fg=ERR_COLOR)
            self.srv_toggle_btn.config(text="▶ Start Portal Server", bg=OK_COLOR)
            if cloud_live:
                self.active_url_var.set(str(proj["cloud_url"]))
                self.url_entry.config(fg=OK_COLOR)
            elif slug:
                self.active_url_var.set(f"http://127.0.0.1:{port}/c/{slug}")
                self.url_entry.config(fg=ERR_COLOR if (proj and proj.get("local_closed")) else MUTED)
            else:
                self.active_url_var.set("(NEW project — enter Title & click Save Project)")
                self.url_entry.config(fg="#4ade80")

        if _TUNNEL.is_running():
            self.tunnel_btn.config(text="■ Stop Public Link", bg="#b91c1c")
            self.tunnel_hint_lbl.config(
                text=f"Cloudflare Tunnel: {_TUNNEL.url or 'Connecting...'}",
                fg=OK_COLOR if _TUNNEL.url else GOLD,
            )
        else:
            self.tunnel_btn.config(text="☁ Start Public Link (Cloudflare)", bg="#0284c7")
            if tunnel.find_cloudflared():
                ts = tunnel.get_tailscale_ip()
                extra = f"  •  Tailscale: http://{ts}:{port}" if ts else ""
                self.tunnel_hint_lbl.config(text=f"cloudflared ready! Click 'Start Public Link' for HTTPS anywhere access.{extra}", fg=MUTED)
            else:
                self.tunnel_hint_lbl.config(text=f"Tip (LAN/Tailscale works now) • For public link install: {tunnel.INSTALL_GUIDE}", fg=WARN_COLOR)

    def _copy_whatsapp_message(self) -> None:
        res = self._ensure_project_saved_and_live_url(require_public=True)
        if not res:
            return
        proj, url = res
        is_cloud = bool(proj.get("cloud_published") and url == proj.get("cloud_url"))
        msg = storage.build_whatsapp_message(proj, "" if is_cloud else url.rsplit("/c/", 1)[0], direct_url=url if is_cloud else "")
        self.win.clipboard_clear()
        self.win.clipboard_append(msg)
        tag = "Permanent 24/7 Cloud" if is_cloud else ("Public HTTPS" if url.startswith("https://") else "Local IP (same Wi-Fi only)")
        self.status_lbl.config(text=f"✔ Copied WhatsApp msg ({tag}) for '{proj['event_title']}' (PIN: {proj['pin']}).", fg=OK_COLOR if url.startswith("https://") else WARN_COLOR)

    def _send_whatsapp_direct(self) -> None:
        res = self._ensure_project_saved_and_live_url(require_public=True)
        if not res:
            return
        proj, url = res
        if not url.startswith("https://"):
            if not messagebox.askyesno(
                "Local IP Only",
                f"Public HTTPS tunnel is not ready yet.\n\nCurrent link is a local IP:\n{url}\n\n"
                "This may NOT open on the client's mobile data.\nSend anyway?",
                parent=self.win,
            ):
                return
        phone = self.whatsapp_var.get().strip() or proj.get("whatsapp_number") or ""
        is_cloud = bool(proj.get("cloud_published") and url == proj.get("cloud_url"))
        msg = storage.build_whatsapp_message(proj, "" if is_cloud else url.rsplit("/c/", 1)[0], direct_url=url if is_cloud else "")
        wa_url = storage.build_whatsapp_direct_url(phone, msg)
        webbrowser.open(wa_url)
        self.status_lbl.config(text=f"✔ Opened WhatsApp with permanent link ({url})!", fg=OK_COLOR)

    def _open_video_studio(self) -> None:
        from . import video_studio_ui
        proj = storage.get_project(self._selected_slug) if self._selected_slug else None
        folder = (proj.get("output_dir") if proj else self.output_dir_var.get()) or ""
        title = (proj.get("event_title") if proj else self.event_title_var.get()) or "3D_Flipbook"
        wa = (self.whatsapp_var.get().strip() or (proj.get("whatsapp_number") if proj else "")) or ""
        video_studio_ui.open_flipbook_video_studio(
            self.win,
            initial_folder=folder,
            initial_title=title,
            initial_whatsapp=wa,
        )

    def _open_in_browser(self) -> None:
        if not _SERVER.is_running():
            self._toggle_server()
            if not _SERVER.is_running():
                return
        slug = self._selected_slug
        url = f"http://127.0.0.1:{_SERVER.port}/c/{slug}" if slug else f"http://127.0.0.1:{_SERVER.port}/"
        webbrowser.open(url)

    # ---------------- Folder Helpers ----------------
    def _pick_dir(self, var: tk.StringVar, title: str) -> None:
        cur = var.get().strip()
        d = filedialog.askdirectory(parent=self.win, title=title, initialdir=cur if os.path.isdir(cur) else None)
        if d:
            var.set(d)

    def _open_dir(self, path: str) -> None:
        if path and os.path.isdir(path):
            try:
                os.startfile(path)  # type: ignore[attr-defined]
            except Exception:
                pass
        else:
            messagebox.showinfo("Open Folder", "Folder does not exist yet.", parent=self.win)

    def _on_close(self) -> None:
        self._stop_voice_playback()
        for pid in (self._pump_id, self._poll_id):
            if pid:
                try:
                    self.win.after_cancel(pid)
                except Exception:
                    pass
        self._pump_id = None
        self._poll_id = None
        self.win.destroy()


_SINGLETON_PORTAL_WIN: Optional[ClientPortalManagerWindow] = None


def open_client_portal(app: Any) -> ClientPortalManagerWindow:
    """Open (or focus) the THAANVI Client Proofing Portal – Studio Manager window."""
    global _SINGLETON_PORTAL_WIN
    if _SINGLETON_PORTAL_WIN is not None:
        try:
            if _SINGLETON_PORTAL_WIN.win.winfo_exists():
                _SINGLETON_PORTAL_WIN.win.deiconify()
                _SINGLETON_PORTAL_WIN.win.lift()
                _SINGLETON_PORTAL_WIN.win.focus_force()
                return _SINGLETON_PORTAL_WIN
        except Exception:
            _SINGLETON_PORTAL_WIN = None
    _SINGLETON_PORTAL_WIN = ClientPortalManagerWindow(app)
    return _SINGLETON_PORTAL_WIN


def open_zoom_viewer(
    master: tk.Misc,
    image_paths: List[str],
    *,
    start_idx: int = 0,
    title: str = "Full-Resolution Album Zoom Viewer",
) -> tk.Toplevel:
    """Interactive Ultra-HD PC Zoom & Pan Viewer (1x to 8x, wheel zoom, drag pan, Prev/Next)."""
    valid = [p for p in image_paths if p and os.path.isfile(p)]
    win = tk.Toplevel(master)
    win.title(f"{title} — Full Zoom (Up to 8×)")
    sw = max(1000, win.winfo_screenwidth())
    sh = max(650, win.winfo_screenheight())
    ww = min(1440, sw - 40)
    hh = min(860, sh - 60)
    win.geometry(f"{ww}x{hh}+{max(6, (sw - ww) // 2)}+{max(6, (sh - hh) // 3)}")
    win.configure(bg=BG_MAIN)

    st: Dict[str, Any] = {
        "idx": max(0, min(len(valid) - 1, start_idx)) if valid else 0,
        "zoom": 1.0,
        "pan_x": 0.0,
        "pan_y": 0.0,
        "drag": None,
        "orig": None,
        "tk_im": None,
    }

    bar = tk.Frame(win, bg=BG_PANEL, padx=10, pady=6, highlightthickness=1, highlightbackground=BORDER)
    bar.pack(fill="x")
    pos_lbl = tk.Label(bar, text="0 / 0", bg=BG_INPUT, fg=GOLD, font=("Segoe UI", 9, "bold"), padx=10, pady=3)
    pos_lbl.pack(side="left", padx=(0, 8))
    zoom_lbl = tk.Label(bar, text="100%", bg=BG_INPUT, fg=ACCENT, font=("Segoe UI", 9, "bold"), padx=8, pady=3)
    zoom_lbl.pack(side="right", padx=(6, 0))

    canvas = tk.Canvas(win, bg="#07090e", highlightthickness=0, cursor="hand2")
    canvas.pack(fill="both", expand=True)

    def _load_cur() -> None:
        if not valid:
            return
        p = valid[st["idx"]]
        try:
            with Image.open(p) as raw:
                st["orig"] = ImageOps.exif_transpose(raw).convert("RGB")
        except Exception:
            st["orig"] = None
        st["zoom"] = 1.0
        st["pan_x"] = 0.0
        st["pan_y"] = 0.0
        pos_lbl.config(text=f"Sheet {st['idx'] + 1}/{len(valid)}  •  {os.path.basename(p)}")
        _paint()

    def _paint() -> None:
        canvas.delete("all")
        im = st["orig"]
        if im is None:
            return
        cw = max(200, canvas.winfo_width() or (ww - 20))
        ch = max(200, canvas.winfo_height() or (hh - 60))
        fit = min(cw / float(im.width), ch / float(im.height))
        scale = fit * float(st["zoom"])
        dw = max(20, int(round(im.width * scale)))
        dh = max(20, int(round(im.height * scale)))
        # Crisp high-res crop optimization when deeply zoomed (keeps 8x instant & ultra-sharp!)
        if st["zoom"] > 1.05 and (dw > cw * 1.4 or dh > ch * 1.4):
            cx_img = im.width / 2.0 - st["pan_x"] / scale
            cy_img = im.height / 2.0 - st["pan_y"] / scale
            sx0 = max(0, int(math.floor(cx_img - cw / (2.0 * scale))))
            sy0 = max(0, int(math.floor(cy_img - ch / (2.0 * scale))))
            sx1 = min(im.width, int(math.ceil(cx_img + cw / (2.0 * scale))))
            sy1 = min(im.height, int(math.ceil(cy_img + ch / (2.0 * scale))))
            if sx1 > sx0 + 2 and sy1 > sy0 + 2:
                crop = im.crop((sx0, sy0, sx1, sy1))
                out_w = max(2, int(round(crop.width * scale)))
                out_h = max(2, int(round(crop.height * scale)))
                rendered = crop.resize((out_w, out_h), Image.Resampling.LANCZOS)
                st["tk_im"] = ImageTk.PhotoImage(rendered)
                draw_x = cw / 2.0 + (sx0 * scale - im.width * scale / 2.0) + st["pan_x"]
                draw_y = ch / 2.0 + (sy0 * scale - im.height * scale / 2.0) + st["pan_y"]
                canvas.create_image(draw_x, draw_y, anchor="nw", image=st["tk_im"])
                zoom_lbl.config(text=f"{int(round(st['zoom'] * 100))}%")
                return
        rendered = im.resize((dw, dh), Image.Resampling.LANCZOS)
        st["tk_im"] = ImageTk.PhotoImage(rendered)
        canvas.create_image(cw / 2.0 + st["pan_x"], ch / 2.0 + st["pan_y"], anchor="center", image=st["tk_im"])
        zoom_lbl.config(text=f"{int(round(st['zoom'] * 100))}%")

    def _set_zoom(val: float) -> None:
        st["zoom"] = max(1.0, min(8.0, float(val)))
        if st["zoom"] <= 1.01:
            st["zoom"] = 1.0
            st["pan_x"] = 0.0
            st["pan_y"] = 0.0
        _paint()

    def _step(delta: int) -> None:
        if not valid:
            return
        st["idx"] = max(0, min(len(valid) - 1, st["idx"] + delta))
        _load_cur()

    for txt, cmd, bg, fg in (
        ("◀ Prev", lambda: _step(-1), "#293249", TEXT),
        ("Next ▶", lambda: _step(1), GOLD, "#111318"),
        ("Fit (1×)", lambda: _set_zoom(1.0), "#293249", TEXT),
        ("2×", lambda: _set_zoom(2.0), "#293249", ACCENT),
        ("4×", lambda: _set_zoom(4.0), "#293249", ACCENT),
        ("8× Full", lambda: _set_zoom(8.0), "#2563eb", "#fff"),
        ("−", lambda: _set_zoom(st["zoom"] / 1.35), "#334155", TEXT),
        ("+", lambda: _set_zoom(st["zoom"] * 1.35), "#334155", TEXT),
    ):
        tk.Button(bar, text=txt, command=cmd, bg=bg, fg=fg, relief="flat", padx=8, pady=3, font=("Segoe UI", 8, "bold"), cursor="hand2").pack(side="left", padx=2)

    def _on_wheel(e):
        factor = 1.22 if e.delta > 0 else (1.0 / 1.22)
        _set_zoom(st["zoom"] * factor)

    def _on_down(e):
        st["drag"] = (e.x, e.y, st["pan_x"], st["pan_y"])
        canvas.config(cursor="fleur")

    def _on_move(e):
        if not st["drag"]:
            return
        dx = e.x - st["drag"][0]
        dy = e.y - st["drag"][1]
        st["pan_x"] = st["drag"][2] + dx
        st["pan_y"] = st["drag"][3] + dy
        _paint()

    def _on_up(_e):
        st["drag"] = None
        canvas.config(cursor="hand2")

    canvas.bind("<MouseWheel>", _on_wheel)
    canvas.bind("<ButtonPress-1>", _on_down)
    canvas.bind("<B1-Motion>", _on_move)
    canvas.bind("<ButtonRelease-1>", _on_up)
    canvas.bind("<Double-Button-1>", lambda _e: _set_zoom(3.0 if st["zoom"] < 2.2 else (6.0 if st["zoom"] < 5.0 else 1.0)))
    canvas.bind("<Configure>", lambda _e: _paint())
    win.bind("<Left>", lambda _e: _step(-1))
    win.bind("<Right>", lambda _e: _step(1))
    win.bind("<Escape>", lambda _e: win.destroy())
    win.after(40, _load_cur)
    return win
