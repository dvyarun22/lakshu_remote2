import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/studio_models.dart';
import '../services/screen_coords.dart';
import '../services/studio_controller.dart';
import '../services/voice_command_router.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

enum _TouchMode { tap, rightClick, drag, scroll }

class LiveScreenPage extends StatefulWidget {
  const LiveScreenPage({
    super.key,
    required this.ctrl,
    required this.onFullscreenChanged,
  });

  final StudioController ctrl;
  final ValueChanged<bool> onFullscreenChanged;

  @override
  State<LiveScreenPage> createState() => _LiveScreenPageState();
}

class _LiveScreenPageState extends State<LiveScreenPage> {
  final TransformationController _transformCtrl = TransformationController();
  Timer? _timer;
  bool _fetching = false;
  bool _streaming = true;
  bool _fullscreen = false;
  bool _landscapeLocked = false;
  _TouchMode _touchMode = _TouchMode.tap;
  bool _ctrlHeld = false;
  bool _shiftHeld = false;

  Uint8List? _frameBytes;
  Size _imageSize = Size.zero;
  int _remoteW = 0;
  int _remoteH = 0;
  String _error = '';
  DateTime? _lastFrameAt;
  String _lastActionLabel = '';
  Offset? _dragStartScene;
  Offset? _dragCurrentScene;
  Offset? _lastTapForDouble;

  @override
  void initState() {
    super.initState();
    _fetchFrame();
    _restartTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _transformCtrl.dispose();
    if (_landscapeLocked || _fullscreen) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (!_streaming) return;
    final ms = widget.ctrl.prefs.screenSettings.intervalMs;
    _timer = Timer.periodic(Duration(milliseconds: ms), (_) => _fetchFrame());
  }

  Future<void> _fetchFrame() async {
    if (_fetching || !mounted) return;
    if (!widget.ctrl.config.isConfigured) {
      setState(() => _error = 'PC IP not configured. Open Settings first.');
      return;
    }
    _fetching = true;
    try {
      final frame = await widget.ctrl.api.fetchScreen(widget.ctrl.prefs.screenSettings);
      final codec = await ui.instantiateImageCodec(frame.bytes);
      final imgInfo = await codec.getNextFrame();
      final decodedSize = Size(
        imgInfo.image.width.toDouble(),
        imgInfo.image.height.toDouble(),
      );
      imgInfo.image.dispose();
      codec.dispose();

      if (!mounted) return;
      setState(() {
        _frameBytes = frame.bytes;
        _imageSize = decodedSize;
        _remoteW = frame.remoteWidth;
        _remoteH = frame.remoteHeight;
        _lastFrameAt = frame.capturedAt;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      _fetching = false;
    }
  }

  Future<void> _sendTouch(Map<String, dynamic> payload, String label) async {
    try {
      await widget.ctrl.api.sendTouch(payload);
      if (mounted) setState(() => _lastActionLabel = label);
      Future.delayed(const Duration(milliseconds: 180), () {
        if (mounted) _fetchFrame();
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Touch failed: $e');
    }
  }

  Future<void> _toggleLandscape() async {
    setState(() => _landscapeLocked = !_landscapeLocked);
    if (_landscapeLocked) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  Future<void> _toggleFullscreen() async {
    setState(() => _fullscreen = !_fullscreen);
    widget.onFullscreenChanged(_fullscreen);
    if (_fullscreen) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _fitScreen() => _transformCtrl.value = Matrix4.identity();

  Future<void> _openDictateAndFillSheet() async {
    final ctrl = widget.ctrl;
    final textCtrl = TextEditingController(text: ctrl.heardText);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: StudioColors.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return AnimatedBuilder(
          animation: ctrl,
          builder: (ctx, _) {
            if (ctrl.listening && ctrl.heardText.isNotEmpty && textCtrl.text != ctrl.heardText) {
              textCtrl.text = ctrl.heardText;
              textCtrl.selection = TextSelection.fromPosition(
                TextPosition(offset: textCtrl.text.length),
              );
            }
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                18,
                18,
                18 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(
                    title: 'Voice Type / Generative Fill',
                    subtitle: 'First tap the prompt box on PC screen, then speak & send',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: textCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: 'e.g. temple sunset bokeh wedding background',
                      labelText: 'Prompt / Text to type on PC',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: ctrl.listening ? StudioColors.danger : StudioColors.goldSoft,
                            foregroundColor: ctrl.listening ? Colors.white : StudioColors.goldBright,
                            side: BorderSide(
                              color: ctrl.listening ? StudioColors.danger : StudioColors.borderGold,
                            ),
                          ),
                          onPressed: () => ctrl.toggleListening(
                            autoSendOnStop: false,
                            onStoppedWithText: (txt) {
                              textCtrl.text = txt;
                            },
                          ),
                          icon: Icon(ctrl.listening ? Icons.stop_rounded : Icons.mic_rounded),
                          label: Text(
                            ctrl.listening
                                ? 'STOP (${ctrl.formattedListenDuration})'
                                : 'Start Mic',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: 'Clear text',
                        onPressed: () {
                          textCtrl.clear();
                          ctrl.clearVoiceTranscript();
                        },
                        icon: const Icon(Icons.clear),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final t = textCtrl.text.trim();
                            if (t.isEmpty) return;
                            Navigator.of(ctx).pop();
                            await ctrl.typeTextOnPc(t, pressEnterAfter: false);
                            Future.delayed(const Duration(milliseconds: 250), _fetchFrame);
                          },
                          icon: const Icon(Icons.keyboard_outlined, size: 18),
                          label: const Text('Type Only'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () async {
                            final t = textCtrl.text.trim();
                            if (t.isEmpty) return;
                            Navigator.of(ctx).pop();
                            await ctrl.typeTextOnPc(t, pressEnterAfter: true);
                            Future.delayed(const Duration(milliseconds: 350), _fetchFrame);
                          },
                          icon: const Icon(Icons.auto_awesome, size: 18),
                          label: const Text('Type + Generate'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final t = textCtrl.text.trim();
                      if (t.isEmpty) return;
                      Navigator.of(ctx).pop();
                      await ctrl.sendVoiceText(t, overrideMode: VoiceTargetMode.auto);
                      Future.delayed(const Duration(milliseconds: 350), _fetchFrame);
                    },
                    icon: const Icon(Icons.record_voice_over, size: 16),
                    label: const Text('Run as Smart Voice Command'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    textCtrl.dispose();
  }

  Future<void> _openStreamSettings() async {
    final current = widget.ctrl.prefs.screenSettings;
    double q = current.quality.toDouble();
    double interval = current.intervalMs.toDouble();
    int width = current.width;

    final saved = await showModalBottomSheet<LiveScreenSettings>(
      context: context,
      backgroundColor: StudioColors.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: 'Live Screen Settings',
                    subtitle: 'Balance clarity and Tailscale/LAN bandwidth',
                  ),
                  const SizedBox(height: 16),
                  Text('JPEG Quality: ${q.round()}%'),
                  Slider(
                    value: q,
                    min: 20,
                    max: 95,
                    divisions: 15,
                    activeColor: StudioColors.gold,
                    onChanged: (v) => setSheetState(() => q = v),
                  ),
                  Text('Refresh Interval: ${interval.round()} ms'),
                  Slider(
                    value: interval,
                    min: 200,
                    max: 3000,
                    divisions: 14,
                    activeColor: StudioColors.gold,
                    onChanged: (v) => setSheetState(() => interval = v),
                  ),
                  const SizedBox(height: 6),
                  const Text('Image Width'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [640, 960, 1280, 1600, 1920].map((w) {
                      return ChoiceChip(
                        label: Text('${w}px'),
                        selected: width == w,
                        selectedColor: StudioColors.gold,
                        labelStyle: TextStyle(
                          color: width == w ? const Color(0xFF141108) : StudioColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) => setSheetState(() => width = w),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(
                        LiveScreenSettings(
                          quality: q.round(),
                          intervalMs: interval.round(),
                          width: width,
                        ),
                      ),
                      child: const Text('Apply Settings'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (saved != null) {
      await widget.ctrl.savePreferences(widget.ctrl.prefs.copyWith(screenSettings: saved));
      _restartTimer();
      _fetchFrame();
    }
  }

  Widget _buildViewport() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        final allowPanZoom = _touchMode == _TouchMode.tap || _touchMode == _TouchMode.rightClick;

        void handleTap(Offset localPos, {bool doubleTap = false}) {
          if (_imageSize == Size.zero) return;
          final scene = _transformCtrl.toScene(localPos);
          final pt = mapScenePointToRemote(
            scenePoint: scene,
            viewportSize: viewportSize,
            imageSize: _imageSize,
            remoteWidth: _remoteW,
            remoteHeight: _remoteH,
          );
          if (!pt.insideImage) return;
          final type = doubleTap
              ? 'double_tap'
              : (_touchMode == _TouchMode.rightClick ? 'right_click' : 'tap');
          final mods = <String>[
            if (_ctrlHeld) 'ctrl',
            if (_shiftHeld) 'shift',
          ];
          final modLabel = mods.isNotEmpty ? '${mods.map((m) => m.toUpperCase()).join("+")}+' : '';
          _sendTouch(
            {
              'type': type,
              ...pt.toPayload(),
              'button': _touchMode == _TouchMode.rightClick ? 'right' : 'left',
              if (mods.isNotEmpty) 'modifiers': mods,
              if (_ctrlHeld) 'ctrl': true,
              if (_shiftHeld) 'shift': true,
            },
            '$modLabel$type (${(pt.nx * 100).round()}%, ${(pt.ny * 100).round()}%)',
          );
        }

        return Container(
          color: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => handleTap(d.localPosition),
                  onDoubleTapDown: (d) => _lastTapForDouble = d.localPosition,
                  onDoubleTap: () {
                    if (_lastTapForDouble != null) {
                      handleTap(_lastTapForDouble!, doubleTap: true);
                    }
                  },
                  onLongPressStart: (d) {
                    if (_imageSize == Size.zero) return;
                    final scene = _transformCtrl.toScene(d.localPosition);
                    final pt = mapScenePointToRemote(
                      scenePoint: scene,
                      viewportSize: viewportSize,
                      imageSize: _imageSize,
                      remoteWidth: _remoteW,
                      remoteHeight: _remoteH,
                    );
                    if (!pt.insideImage) return;
                    _sendTouch(
                      {'type': 'right_click', 'button': 'right', ...pt.toPayload()},
                      'right_click (${(pt.nx * 100).round()}%, ${(pt.ny * 100).round()}%)',
                    );
                  },
                  onPanStart: allowPanZoom
                      ? null
                      : (d) {
                          _dragStartScene = _transformCtrl.toScene(d.localPosition);
                          _dragCurrentScene = _dragStartScene;
                        },
                  onPanUpdate: allowPanZoom
                      ? null
                      : (d) {
                          if (_touchMode == _TouchMode.scroll) {
                            final pt = mapScenePointToRemote(
                              scenePoint: _transformCtrl.toScene(d.localPosition),
                              viewportSize: viewportSize,
                              imageSize: _imageSize,
                              remoteWidth: _remoteW,
                              remoteHeight: _remoteH,
                            );
                            if (d.delta.dy.abs() > 3) {
                              _sendTouch(
                                {
                                  'type': 'scroll',
                                  'dy': (-d.delta.dy).round(),
                                  ...pt.toPayload(),
                                },
                                'scroll ${d.delta.dy > 0 ? "up" : "down"}',
                              );
                            }
                          } else {
                            _dragCurrentScene = _transformCtrl.toScene(d.localPosition);
                          }
                        },
                  onPanEnd: allowPanZoom
                      ? null
                      : (_) {
                          if (_touchMode == _TouchMode.drag &&
                              _dragStartScene != null &&
                              _dragCurrentScene != null &&
                              _imageSize != Size.zero) {
                            final start = mapScenePointToRemote(
                              scenePoint: _dragStartScene!,
                              viewportSize: viewportSize,
                              imageSize: _imageSize,
                              remoteWidth: _remoteW,
                              remoteHeight: _remoteH,
                            );
                            final end = mapScenePointToRemote(
                              scenePoint: _dragCurrentScene!,
                              viewportSize: viewportSize,
                              imageSize: _imageSize,
                              remoteWidth: _remoteW,
                              remoteHeight: _remoteH,
                            );
                            if (start.insideImage) {
                              _sendTouch(
                                {
                                  'type': 'drag',
                                  'x': start.nx,
                                  'y': start.ny,
                                  'x2': end.nx,
                                  'y2': end.ny,
                                  'from': start.toPayload(),
                                  'to': end.toPayload(),
                                },
                                'drag → (${(end.nx * 100).round()}%, ${(end.ny * 100).round()}%)',
                              );
                            }
                          }
                          _dragStartScene = null;
                          _dragCurrentScene = null;
                        },
                  child: InteractiveViewer(
                    transformationController: _transformCtrl,
                    panEnabled: allowPanZoom,
                    scaleEnabled: allowPanZoom,
                    minScale: 1.0,
                    maxScale: 5.0,
                    child: SizedBox(
                      width: viewportSize.width,
                      height: viewportSize.height,
                      child: _frameBytes != null
                          ? Image.memory(
                              _frameBytes!,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                            )
                          : Center(
                              child: _error.isNotEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: ErrorBanner(
                                        message: _error,
                                        onRetry: _fetchFrame,
                                        onOpenSettings: () =>
                                            widget.ctrl.selectSection(StudioSection.settings),
                                      ),
                                    )
                                  : const CircularProgressIndicator(color: StudioColors.gold),
                            ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.68),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: StudioColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: _error.isEmpty && _streaming ? StudioColors.success : StudioColors.warning,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _lastActionLabel.isNotEmpty
                            ? _lastActionLabel
                            : (_lastFrameAt != null
                                ? '${_imageSize.width.round()}×${_imageSize.height.round()}'
                                : 'Connecting...'),
                        style: const TextStyle(fontSize: 11, color: StudioColors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
              // Floating Voice / Generative Fill button directly on Live PC Screen
              Positioned(
                bottom: 12,
                right: 12,
                child: FloatingActionButton.extended(
                  heroTag: 'live_voice_fab',
                  backgroundColor: widget.ctrl.listening ? StudioColors.danger : StudioColors.gold,
                  foregroundColor: widget.ctrl.listening ? Colors.white : const Color(0xFF141108),
                  onPressed: _openDictateAndFillSheet,
                  icon: Icon(widget.ctrl.listening ? Icons.stop_rounded : Icons.mic_rounded),
                  label: Text(
                    widget.ctrl.listening ? widget.ctrl.formattedListenDuration : 'Voice / Fill',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (_fullscreen)
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: Colors.black54),
                    onPressed: _toggleFullscreen,
                    icon: const Icon(Icons.fullscreen_exit, color: StudioColors.goldBright),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.ctrl.prefs.screenSettings;

    if (_fullscreen) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(child: _buildViewport()),
              _buildShortcutsBar(compact: true),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        // Top toolbar (clean, compact so pills don't clip)
        Container(
          color: StudioColors.surface,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: _streaming ? 'Pause live feed' : 'Resume live feed',
                onPressed: () {
                  setState(() => _streaming = !_streaming);
                  _restartTimer();
                },
                icon: Icon(
                  _streaming ? Icons.pause_circle_outline : Icons.play_circle_outline,
                  color: _streaming ? StudioColors.goldBright : StudioColors.textSecondary,
                ),
              ),
              IconButton(
                tooltip: 'Fit screen',
                onPressed: _fitScreen,
                icon: const Icon(Icons.fit_screen, color: StudioColors.textPrimary),
              ),
              IconButton(
                tooltip: 'Landscape lock',
                onPressed: _toggleLandscape,
                icon: Icon(
                  Icons.screen_rotation_rounded,
                  color: _landscapeLocked ? StudioColors.goldBright : StudioColors.textSecondary,
                ),
              ),
              IconButton(
                tooltip: 'Fullscreen',
                onPressed: _toggleFullscreen,
                icon: const Icon(Icons.fullscreen_rounded, color: StudioColors.textPrimary),
              ),
              IconButton(
                tooltip: 'Stream settings',
                onPressed: _openStreamSettings,
                icon: const Icon(Icons.tune_rounded, color: StudioColors.gold),
              ),
              const Spacer(),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: StatusPill(
                    label: '${s.width}p • Q${s.quality}',
                    color: StudioColors.gold,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_error.isNotEmpty && _frameBytes != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: ErrorBanner(message: _error, onRetry: _fetchFrame),
          ),
        Expanded(child: _buildViewport()),
        if (_ctrlHeld || _shiftHeld)
          Container(
            width: double.infinity,
            color: StudioColors.goldSoft,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                const Icon(Icons.check_box, size: 14, color: StudioColors.goldBright),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${[if (_ctrlHeld) "CTRL", if (_shiftHeld) "SHIFT"].join("+")} HELD — Tap each mask/layer on PC screen to multi-select',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: StudioColors.goldBright,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() {
                    _ctrlHeld = false;
                    _shiftHeld = false;
                  }),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'Release',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: StudioColors.danger),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Container(
          color: StudioColors.surface,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              _modeChip(_TouchMode.tap, 'Tap', Icons.touch_app),
              const SizedBox(width: 5),
              _modeChip(_TouchMode.rightClick, 'Right', Icons.mouse),
              const SizedBox(width: 5),
              _modeChip(_TouchMode.drag, 'Drag', Icons.open_with),
              const SizedBox(width: 5),
              _modeChip(_TouchMode.scroll, 'Scroll', Icons.swap_vert),
              const SizedBox(width: 5),
              _modifierChip('Ctrl', _ctrlHeld, () => setState(() => _ctrlHeld = !_ctrlHeld)),
              const SizedBox(width: 5),
              _modifierChip('Shift', _shiftHeld, () => setState(() => _shiftHeld = !_shiftHeld)),
            ],
          ),
        ),
        _buildShortcutsBar(),
      ],
    );
  }

  Widget _modifierChip(String label, bool active, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: active ? StudioColors.gold : StudioColors.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? StudioColors.goldBright : StudioColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              active ? Icons.check_box : Icons.check_box_outline_blank,
              size: 13,
              color: active ? const Color(0xFF141108) : StudioColors.textSecondary,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: active ? const Color(0xFF141108) : StudioColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeChip(_TouchMode mode, String label, IconData icon) {
    final active = _touchMode == mode;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _touchMode = mode),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? StudioColors.goldSoft : StudioColors.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? StudioColors.gold : StudioColors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: active ? StudioColors.goldBright : StudioColors.textSecondary),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: active ? StudioColors.goldBright : StudioColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShortcutsBar({bool compact = false}) {
    return Container(
      color: StudioColors.surfaceElevated,
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: compact ? 6 : 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _keyBtn('Ctrl+Z', () => _sendTouch({'type': 'hotkey', 'keys': ['ctrl', 'z']}, 'Ctrl+Z')),
                  const SizedBox(width: 6),
                  _keyBtn('Ctrl+S', () => _sendTouch({'type': 'hotkey', 'keys': ['ctrl', 's']}, 'Ctrl+S')),
                  const SizedBox(width: 6),
                  _keyBtn('Save As', () => _sendTouch({'type': 'hotkey', 'keys': ['ctrl', 'shift', 's']}, 'Ctrl+Shift+S')),
                  const SizedBox(width: 6),
                  _keyBtn('Save Copy', () => _sendTouch({'type': 'hotkey', 'keys': ['ctrl', 'alt', 's']}, 'Ctrl+Alt+S')),
                  const SizedBox(width: 6),
                  _keyBtn('F7', () => _sendTouch({'type': 'hotkey', 'keys': ['f7']}, 'F7 Layers')),
                  const SizedBox(width: 6),
                  _keyBtn('Enter', () => _sendTouch({'type': 'hotkey', 'keys': ['enter']}, 'Enter')),
                  const SizedBox(width: 6),
                  _keyBtn('Esc', () => _sendTouch({'type': 'hotkey', 'keys': ['esc']}, 'Esc')),
                  const SizedBox(width: 6),
                  _keyBtn('Alt+Tab', () => _sendTouch({'type': 'hotkey', 'keys': ['alt', 'tab']}, 'Alt+Tab')),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: StudioColors.danger,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            ),
            onPressed: () => widget.ctrl.triggerEmergencyStop(),
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: const Text('STOP', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _keyBtn(String label, VoidCallback onTap) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        minimumSize: Size.zero,
      ),
      onPressed: onTap,
      child: Text(label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
  }
}
