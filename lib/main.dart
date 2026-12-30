import 'package:flutter/material.dart';

import 'screens/album_manager_screen.dart';
import 'screens/flipbook_showcase_screen.dart';
import 'screens/home_screen.dart';
import 'screens/job_queue_screen.dart';
import 'screens/live_screen_page.dart';
import 'screens/manual_ai_album_screen.dart';
import 'screens/photo_browser_screen.dart';
import 'screens/photoshop_control_screen.dart';
import 'screens/psd_browser_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/voice_control_screen.dart';
import 'services/studio_controller.dart';
import 'theme/studio_theme.dart';
import 'widgets/common_widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LakshuApp());
}

/// Kept as `LakshuApp` to preserve compatibility with the existing project entry point.
class LakshuApp extends StatefulWidget {
  const LakshuApp({super.key, this.controller});

  final StudioController? controller;

  @override
  State<LakshuApp> createState() => _LakshuAppState();
}

class _LakshuAppState extends State<LakshuApp> {
  late final StudioController _ctrl;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _ctrl = widget.controller ?? StudioController();
    _ctrl.init();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _ctrl.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'THAANVI Mobile Studio Pro',
      debugShowCheckedModeBanner: false,
      theme: StudioTheme.dark(),
      home: StudioShell(ctrl: _ctrl),
    );
  }
}

class _NavItemMeta {
  const _NavItemMeta(this.section, this.label, this.shortLabel, this.icon);
  final StudioSection section;
  final String label;
  final String shortLabel;
  final IconData icon;
}

const List<_NavItemMeta> _allSections = [
  _NavItemMeta(StudioSection.home, 'HOME', 'Home', Icons.home_rounded),
  _NavItemMeta(StudioSection.flipbooks, 'MY 3D ALBUMS', '3D Albums', Icons.menu_book_rounded),
  _NavItemMeta(StudioSection.manualAiAlbum, 'MANUAL AI ALBUM', 'AI Album', Icons.auto_awesome_mosaic),
  _NavItemMeta(StudioSection.voice, 'VOICE CONTROL', 'Voice', Icons.mic_rounded),
  _NavItemMeta(StudioSection.liveScreen, 'LIVE PC SCREEN', 'Screen', Icons.desktop_windows_rounded),
  _NavItemMeta(StudioSection.albumManager, 'ALBUM MANAGER', 'Album', Icons.photo_album_outlined),
  _NavItemMeta(StudioSection.photoBrowser, 'PHOTO BROWSER', 'Photos', Icons.photo_library_outlined),
  _NavItemMeta(StudioSection.psdBrowser, 'PSD BROWSER', 'PSDs', Icons.style_outlined),
  _NavItemMeta(StudioSection.photoshopControl, 'PHOTOSHOP CONTROL', 'PS Ctrl', Icons.tune_rounded),
  _NavItemMeta(StudioSection.jobQueue, 'JOB QUEUE', 'Jobs', Icons.playlist_play_rounded),
  _NavItemMeta(StudioSection.settings, 'SETTINGS', 'Settings', Icons.settings_rounded),
];

class StudioShell extends StatefulWidget {
  const StudioShell({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  bool _liveFullscreen = false;

  @override
  void initState() {
    super.initState();
    widget.ctrl.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.ctrl.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  int _bottomNavIndex(StudioSection section) {
    switch (section) {
      case StudioSection.home:
        return 0;
      case StudioSection.voice:
        return 1;
      case StudioSection.liveScreen:
        return 2;
      case StudioSection.flipbooks:
      case StudioSection.manualAiAlbum:
      case StudioSection.albumManager:
      case StudioSection.photoBrowser:
      case StudioSection.psdBrowser:
      case StudioSection.photoshopControl:
      case StudioSection.jobQueue:
        return 3;
      case StudioSection.settings:
        return 4;
    }
  }

  String _titleFor(StudioSection section) {
    final meta = _allSections.firstWhere((s) => s.section == section);
    return meta.label;
  }

  Widget _bodyFor(StudioSection section) {
    switch (section) {
      case StudioSection.home:
        return HomeScreen(ctrl: widget.ctrl);
      case StudioSection.flipbooks:
        return FlipbookShowcaseScreen(ctrl: widget.ctrl);
      case StudioSection.manualAiAlbum:
        return ManualAiAlbumScreen(ctrl: widget.ctrl);
      case StudioSection.voice:
        return VoiceControlScreen(ctrl: widget.ctrl);
      case StudioSection.liveScreen:
        return LiveScreenPage(
          ctrl: widget.ctrl,
          onFullscreenChanged: (fs) {
            if (mounted) setState(() => _liveFullscreen = fs);
          },
        );
      case StudioSection.albumManager:
        return AlbumManagerScreen(ctrl: widget.ctrl);
      case StudioSection.photoBrowser:
        return PhotoBrowserScreen(ctrl: widget.ctrl);
      case StudioSection.psdBrowser:
        return PsdBrowserScreen(ctrl: widget.ctrl);
      case StudioSection.photoshopControl:
        return PhotoshopControlScreen(ctrl: widget.ctrl);
      case StudioSection.jobQueue:
        return JobQueueScreen(ctrl: widget.ctrl);
      case StudioSection.settings:
        return SettingsScreen(ctrl: widget.ctrl);
    }
  }

  bool _isStudioSubSection(StudioSection s) {
    return s == StudioSection.flipbooks ||
        s == StudioSection.manualAiAlbum ||
        s == StudioSection.albumManager ||
        s == StudioSection.photoBrowser ||
        s == StudioSection.psdBrowser ||
        s == StudioSection.photoshopControl ||
        s == StudioSection.jobQueue;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final section = ctrl.activeSection;

    if (section == StudioSection.liveScreen && _liveFullscreen) {
      return _bodyFor(section);
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_titleFor(section)),
            Text(
              ctrl.status.connected
                  ? (ctrl.status.legacyOnly ? 'Connected • Legacy mode' : 'THAANVI PC • Online')
                  : 'THAANVI PC • Offline',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: ctrl.status.connected ? StudioColors.success : StudioColors.textMuted,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Emergency Stop',
            onPressed: () async {
              final ok = await showStudioConfirmDialog(
                context,
                title: 'Emergency Stop?',
                message: 'Immediately stop running automation on the PC?',
                confirmLabel: 'STOP',
                destructive: true,
              );
              if (ok) ctrl.triggerEmergencyStop();
            },
            icon: const Icon(Icons.stop_circle_outlined, color: StudioColors.danger),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => ctrl.selectSection(StudioSection.settings),
            icon: const Icon(Icons.settings_outlined, color: StudioColors.gold),
          ),
        ],
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: const BoxDecoration(
                  color: StudioColors.surfaceElevated,
                  border: Border(bottom: BorderSide(color: StudioColors.borderGold)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'THAANVI',
                      style: TextStyle(
                        color: StudioColors.goldBright,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.0,
                      ),
                    ),
                    const Text(
                      'MOBILE STUDIO PRO',
                      style: TextStyle(
                        color: StudioColors.textSecondary,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    StatusPill(
                      label: ctrl.status.connected ? ctrl.config.displayAddress : 'Disconnected',
                      color: ctrl.status.connected ? StudioColors.success : StudioColors.danger,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: _allSections.map((item) {
                    final active = item.section == section;
                    return ListTile(
                      selected: active,
                      selectedTileColor: StudioColors.goldSoft,
                      leading: Icon(
                        item.icon,
                        color: active ? StudioColors.goldBright : StudioColors.textSecondary,
                      ),
                      title: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          color: active ? StudioColors.goldBright : StudioColors.textPrimary,
                          letterSpacing: 0.5,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        ctrl.selectSection(item.section);
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_isStudioSubSection(section))
              Container(
                color: StudioColors.surface,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _studioTab(StudioSection.flipbooks, '3D Albums', Icons.menu_book_rounded),
                      _studioTab(StudioSection.manualAiAlbum, 'AI Album', Icons.auto_awesome_mosaic),
                      _studioTab(StudioSection.albumManager, 'Album', Icons.photo_album_outlined),
                      _studioTab(StudioSection.photoBrowser, 'Photos', Icons.photo_library_outlined),
                      _studioTab(StudioSection.psdBrowser, 'PSDs', Icons.style_outlined),
                      _studioTab(StudioSection.photoshopControl, 'PS Ctrl', Icons.tune_rounded),
                      _studioTab(StudioSection.jobQueue, 'Jobs', Icons.playlist_play_rounded),
                    ],
                  ),
                ),
              ),
            Expanded(child: _bodyFor(section)),
          ],
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _bottomNavIndex(section),
        onTap: (idx) {
          switch (idx) {
            case 0:
              ctrl.selectSection(StudioSection.home);
            case 1:
              ctrl.selectSection(StudioSection.voice);
            case 2:
              ctrl.selectSection(StudioSection.liveScreen);
            case 3:
              if (!_isStudioSubSection(section)) {
                ctrl.selectSection(StudioSection.albumManager);
              }
            case 4:
              ctrl.selectSection(StudioSection.settings);
          }
        },
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home_rounded), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.mic_rounded), label: 'Voice'),
          BottomNavigationBarItem(icon: Icon(Icons.desktop_windows_rounded), label: 'Screen'),
          BottomNavigationBarItem(icon: Icon(Icons.auto_awesome_mosaic_outlined), label: 'Studio'),
          BottomNavigationBarItem(icon: Icon(Icons.settings_rounded), label: 'Settings'),
        ],
      ),
    );
  }

  Widget _studioTab(StudioSection s, String label, IconData icon) {
    final active = widget.ctrl.activeSection == s;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(
          icon,
          size: 16,
          color: active ? const Color(0xFF141108) : StudioColors.gold,
        ),
        label: Text(label),
        selected: active,
        selectedColor: StudioColors.gold,
        labelStyle: TextStyle(
          color: active ? const Color(0xFF141108) : StudioColors.textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
        onSelected: (_) => widget.ctrl.selectSection(s),
      ),
    );
  }
}
