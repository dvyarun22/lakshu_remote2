import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/flipbook_models.dart';
import '../services/flipbook_service.dart';
import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

/// Owner-private 3D Album Flipbook portfolio hub inside THAANVI Mobile Studio Pro.
/// Works offline (saved on phone), via GitHub Cloud (`albums/`), and via local PC server.
class FlipbookShowcaseScreen extends StatefulWidget {
  const FlipbookShowcaseScreen({
    super.key,
    required this.ctrl,
    this.serviceOverride,
  });

  final StudioController ctrl;
  final FlipbookService? serviceOverride;

  /// Opens the portfolio hub as a full-screen route (e.g. from Home card).
  static Future<void> openFullScreen(BuildContext context, StudioController ctrl) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: StudioColors.bg,
          appBar: AppBar(
            title: const Text('MY 3D ALBUMS'),
          ),
          body: SafeArea(child: FlipbookShowcaseScreen(ctrl: ctrl)),
        ),
      ),
    );
  }

  @override
  State<FlipbookShowcaseScreen> createState() => _FlipbookShowcaseScreenState();
}

class _FlipbookShowcaseScreenState extends State<FlipbookShowcaseScreen> {
  late final FlipbookService _service;
  late final bool _ownsService;

  List<FlipbookProject> _projects = const [];
  bool _loading = true;
  String _error = '';
  String _filter = 'all'; // 'all', 'offline', 'cloud', 'pc'

  String _downloadingSlug = '';
  double _downloadProgress = 0;
  String _downloadStatus = '';

  @override
  void initState() {
    super.initState();
    _ownsService = widget.serviceOverride == null;
    _service = widget.serviceOverride ?? FlipbookService();
    _loadProjects();
  }

  @override
  void dispose() {
    if (_ownsService) _service.dispose();
    super.dispose();
  }

  Future<void> _loadProjects() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final list = await _service.loadAllProjects(
        pcConfig: widget.ctrl.config,
        includeCloud: true,
        includePc: widget.ctrl.status.connected,
      );
      if (!mounted) return;
      setState(() {
        _projects = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _openProject(FlipbookProject project) async {
    FlipbookProject ready = project;
    if (!project.isOfflineReady && !project.manifestLoaded) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(
          child: Card(
            color: StudioColors.surfaceElevated,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: StudioColors.goldBright),
                  ),
                  SizedBox(width: 14),
                  Text('Opening 3D Album...'),
                ],
              ),
            ),
          ),
        ),
      );
      try {
        ready = await _service.loadProjectManifest(project, pcConfig: widget.ctrl.config);
      } finally {
        if (mounted) Navigator.of(context, rootNavigator: true).pop();
      }
      // Cache loaded manifest in memory list so second open is instant.
      if (mounted && ready.sheets.isNotEmpty) {
        setState(() {
          _projects = _projects.map((p) => p.slug == ready.slug ? ready : p).toList();
        });
      }
    }

    if (!mounted) return;
    if (ready.sheets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No album sheets found for "${ready.title}". Check internet or PC connection.'),
          backgroundColor: StudioColors.danger,
        ),
      );
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FlipbookViewerPage(project: ready),
      ),
    );
  }

  Future<void> _saveOffline(FlipbookProject project) async {
    if (_downloadingSlug.isNotEmpty) return;
    setState(() {
      _downloadingSlug = project.slug;
      _downloadProgress = 0;
      _downloadStatus = 'Preparing offline copy...';
    });
    try {
      final saved = await _service.downloadProjectOffline(
        project,
        pcConfig: widget.ctrl.config,
        onProgress: (p, st) {
          if (mounted) {
            setState(() {
              _downloadProgress = p;
              _downloadStatus = st;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _projects = _projects.map((x) => x.slug == saved.slug ? saved : x).toList();
        _downloadingSlug = '';
        _downloadProgress = 0;
        _downloadStatus = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved "${saved.title}" offline (${saved.cachedSheetCount} sheets).'),
          backgroundColor: StudioColors.success,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloadingSlug = '';
        _downloadProgress = 0;
        _downloadStatus = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Offline save failed: $e'),
          backgroundColor: StudioColors.danger,
        ),
      );
    }
  }

  Future<void> _removeOffline(FlipbookProject project) async {
    final ok = await showStudioConfirmDialog(
      context,
      title: 'Remove Offline Copy?',
      message: 'Delete downloaded sheets for "${project.title}" from phone storage? Cloud/PC copies stay safe.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok) return;
    await _service.removeOfflineProject(project.slug);
    await _loadProjects();
  }

  List<FlipbookProject> get _filteredProjects {
    return _projects.where((p) {
      switch (_filter) {
        case 'offline':
          return p.isOfflineReady;
        case 'cloud':
          return p.source == FlipbookSource.cloud;
        case 'pc':
          return p.source == FlipbookSource.pc;
        default:
          return true;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final list = _filteredProjects;
    final offlineCnt = _projects.where((p) => p.isOfflineReady).length;

    return Column(
      children: [
        Container(
          color: StudioColors.surface,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'OWNER SAMPLE SHOWCASE • 3D FLIPBOOK',
                          style: TextStyle(
                            color: StudioColors.goldBright,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Straight: 16:24  •  Rotate Horizontal: 12:36 Full View',
                          style: TextStyle(color: StudioColors.textSecondary, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Refresh albums',
                    onPressed: _loading ? null : _loadProjects,
                    icon: _loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.gold),
                          )
                        : const Icon(Icons.refresh, color: StudioColors.gold),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _filterChip('all', 'All (${_projects.length})'),
                    const SizedBox(width: 6),
                    _filterChip('offline', 'Offline ($offlineCnt)'),
                    const SizedBox(width: 6),
                    _filterChip('cloud', 'Cloud'),
                    const SizedBox(width: 6),
                    _filterChip('pc', 'PC Server'),
                    const SizedBox(width: 8),
                    const StatusPill(label: 'Private • No PIN', color: StudioColors.goldBright),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: ErrorBanner(message: _error, onRetry: _loadProjects),
          ),
        Expanded(
          child: RefreshIndicator(
            color: StudioColors.goldBright,
            backgroundColor: StudioColors.surfaceElevated,
            onRefresh: _loadProjects,
            child: _loading && _projects.isEmpty
                ? const Center(child: CircularProgressIndicator(color: StudioColors.goldBright))
                : list.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 48),
                          EmptyStateBox(
                            icon: Icons.menu_book_outlined,
                            title: _filter == 'offline' ? 'No Offline Albums Saved Yet' : 'No 3D Album Projects Found',
                            message: _filter == 'offline'
                                ? 'Switch to All and tap "Save Offline" on any project to carry it without internet.'
                                : 'Publish a project from THAANVI Album Studio or connect your PC to browse local flipbooks.',
                            actionLabel: 'Refresh Albums',
                            onAction: _loadProjects,
                          ),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (_, idx) => _buildProjectCard(list[idx]),
                      ),
          ),
        ),
      ],
    );
  }

  Widget _filterChip(String value, String label) {
    final active = _filter == value;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      selectedColor: StudioColors.gold,
      labelStyle: TextStyle(
        color: active ? const Color(0xFF141108) : StudioColors.textPrimary,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
      onSelected: (_) => setState(() => _filter = value),
    );
  }

  Widget _buildProjectCard(FlipbookProject project) {
    final isDownloading = _downloadingSlug == project.slug;
    final sheetCnt = project.effectiveSheetCount;
    final badgeColor = project.isOfflineReady
        ? StudioColors.success
        : (project.source == FlipbookSource.pc ? StudioColors.info : StudioColors.goldBright);
    final badgeLabel = project.isOfflineReady
        ? 'OFFLINE READY'
        : (project.source == FlipbookSource.pc ? 'PC SERVER' : 'CLOUD');

    return StudioCard(
      highlightGold: project.isOfflineReady,
      onTap: () => _openProject(project),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: project.hasCover ? 1.55 : 2.35,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(color: const Color(0xFF0B0D12)),
                  _buildSmartImage(
                    localPath: project.previewThumbLocal,
                    remoteUrl: project.previewThumbUrl,
                    fit: BoxFit.cover,
                    fallbackIcon: Icons.menu_book_rounded,
                  ),
                  // Gradient scrim for crisp badges
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Container(
                      height: 46,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black.withOpacity(0.75)],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: StatusPill(label: badgeLabel, color: badgeColor),
                  ),
                  if (!project.active)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.82),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: StudioColors.warning),
                        ),
                        child: const Text(
                          'Client Stopped • Owner Only',
                          style: TextStyle(color: StudioColors.warning, fontSize: 10, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 8,
                    left: 8,
                    child: Text(
                      sheetCnt > 0 ? '$sheetCnt Sheets • 16:24 / 12:36' : 'Tap to Open 3D Album',
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            project.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: StudioColors.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            project.studio,
            style: const TextStyle(fontSize: 11.5, color: StudioColors.textSecondary),
          ),
          if (isDownloading) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: _downloadProgress > 0 ? _downloadProgress : null,
              color: StudioColors.goldBright,
              backgroundColor: StudioColors.surfaceHighest,
            ),
            const SizedBox(height: 4),
            Text(
              _downloadStatus,
              style: const TextStyle(fontSize: 11, color: StudioColors.goldBright, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _openProject(project),
                  icon: const Icon(Icons.auto_stories_rounded, size: 18),
                  label: const Text('Open 3D Album'),
                ),
              ),
              const SizedBox(width: 8),
              if (project.isOfflineReady)
                IconButton.outlined(
                  tooltip: 'Remove offline copy',
                  onPressed: () => _removeOffline(project),
                  icon: const Icon(Icons.offline_pin_rounded, color: StudioColors.success),
                )
              else
                OutlinedButton.icon(
                  onPressed: isDownloading ? null : () => _saveOffline(project),
                  icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                  label: const Text('Save'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Full-screen edge-to-edge 3D Album Flipbook Showcase Viewer.
///   - Portrait (straight) phone -> 16:24 (2:3) half-page / portrait showcase
///   - Landscape (horizontal) phone -> 12:36 (3:1) full panoramic double-page spread
///   - Smooth Matrix4 Y-axis 3D page turn animation + dynamic spine shadow
///   - Pinch-to-zoom (up to 4x) + double-tap reset + tap center to hide UI for studio demos!
class FlipbookViewerPage extends StatefulWidget {
  const FlipbookViewerPage({
    super.key,
    required this.project,
    this.initialMode = FlipbookViewMode.auto,
  });

  final FlipbookProject project;
  final FlipbookViewMode initialMode;

  @override
  State<FlipbookViewerPage> createState() => _FlipbookViewerPageState();
}

class _FlipbookViewerPageState extends State<FlipbookViewerPage> with SingleTickerProviderStateMixin {
  late FlipbookViewMode _mode;
  bool _landscapeLocked = false;
  bool _showHud = true;
  bool _halfPageInPortrait = true; // true = crisp left/right half in 16:24 portrait; false = whole spread fit

  // 3D flip animation state
  late final AnimationController _flipCtrl;
  int _currentIndex = 0;
  int _targetIndex = 0;
  int _flipDirection = 1; // +1 forward (next), -1 backward (prev)
  bool _isFlipping = false;

  // Zoom state
  final TransformationController _zoomCtrl = TransformationController();
  double _currentScale = 1.0;

  double _dragAccumX = 0;
  bool _lastIs16x24 = true;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _flipCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _currentIndex = _targetIndex;
            _isFlipping = false;
          });
          _flipCtrl.reset();
          _precacheNeighbors();
        }
      });
    _zoomCtrl.addListener(() {
      final sc = _zoomCtrl.value.getMaxScaleOnAxis();
      if ((sc - _currentScale).abs() > 0.02 && mounted) {
        setState(() => _currentScale = sc);
      }
    });
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _flipCtrl.dispose();
    _zoomCtrl.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  void _toggleLandscapeLock() {
    setState(() => _landscapeLocked = !_landscapeLocked);
    if (_landscapeLocked) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  List<FlipbookPageItem> _buildPages(bool is16x24Mode) {
    final p = widget.project;
    final pages = <FlipbookPageItem>[];

    // Front cover
    pages.add(FlipbookPageItem(
      title: p.title,
      subtitle: p.hasCover ? 'Front Cover' : '${p.effectiveSheetCount} Sheet(s) • Tap to Open',
      isCoverFront: true,
      remoteUrl: p.hasCover ? p.coverFrontUrl : '',
      localPath: p.hasCover ? p.coverFrontLocal : '',
    ));

    // Spread sheets
    final useHalfSlices = is16x24Mode && _halfPageInPortrait;
    for (final sh in p.sheets) {
      if (useHalfSlices) {
        pages.add(FlipbookPageItem(
          title: sh.label,
          subtitle: 'Left Page (16:24)',
          sheet: sh,
          remoteUrl: sh.remoteUrl,
          localPath: sh.localPath,
          halfSlice: 0,
        ));
        pages.add(FlipbookPageItem(
          title: sh.label,
          subtitle: 'Right Page (16:24)',
          sheet: sh,
          remoteUrl: sh.remoteUrl,
          localPath: sh.localPath,
          halfSlice: 1,
        ));
      } else {
        pages.add(FlipbookPageItem(
          title: sh.label,
          subtitle: is16x24Mode ? 'Full Spread in 16:24 Frame' : '12:36 Full Spread',
          sheet: sh,
          remoteUrl: sh.remoteUrl,
          localPath: sh.localPath,
        ));
      }
    }

    // Back cover
    pages.add(FlipbookPageItem(
      title: 'Thank You!',
      subtitle: p.hasCover ? 'Back Cover' : '${p.title} • End of Album',
      isCoverBack: true,
      remoteUrl: p.hasCover ? p.coverBackUrl : '',
      localPath: p.hasCover ? p.coverBackLocal : '',
    ));

    return pages;
  }

  void _precacheNeighbors() {
    if (!mounted) return;
    final pages = _buildPages(_lastIs16x24);
    for (final idx in [_currentIndex + 1, _currentIndex + 2, _currentIndex - 1]) {
      if (idx < 0 || idx >= pages.length) continue;
      final item = pages[idx];
      if (item.localPath.isNotEmpty) {
        final f = File(item.localPath);
        if (f.existsSync()) {
          precacheImage(FileImage(f), context);
        }
      } else if (item.remoteUrl.isNotEmpty) {
        precacheImage(NetworkImage(item.remoteUrl), context);
      }
    }
  }

  void _flipTo(int nextIdx, int totalPages) {
    if (_isFlipping || nextIdx == _currentIndex || nextIdx < 0 || nextIdx >= totalPages) return;
    if (_currentScale > 1.05) {
      _zoomCtrl.value = Matrix4.identity();
    }
    setState(() {
      _flipDirection = nextIdx > _currentIndex ? 1 : -1;
      _targetIndex = nextIdx;
      _isFlipping = true;
    });
    _flipCtrl.forward(from: 0);
  }

  void _toggleZoom() {
    if (_currentScale > 1.15) {
      _zoomCtrl.value = Matrix4.identity();
    } else {
      _zoomCtrl.value = Matrix4.identity()..scale(2.2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isLandscapeDevice = media.orientation == Orientation.landscape;
    final is16x24 = FlipbookProject.isRatio16x24(
      mode: _mode,
      isLandscapeDevice: isLandscapeDevice,
    );
    if (is16x24 != _lastIs16x24) {
      // Preserve logical sheet position when switching between 16:24 half-pages and 12:36 full spreads!
      final oldPages = _buildPages(_lastIs16x24);
      final oldItem = _currentIndex < oldPages.length ? oldPages[_currentIndex] : null;
      final newPages = _buildPages(is16x24);
      if (oldItem?.sheet != null) {
        final found = newPages.indexWhere((pg) => pg.sheet?.index == oldItem!.sheet!.index);
        if (found >= 0) _currentIndex = found;
      } else if (oldItem?.isCoverBack == true) {
        _currentIndex = newPages.length - 1;
      } else {
        _currentIndex = 0;
      }
      _targetIndex = _currentIndex;
      _lastIs16x24 = is16x24;
    }

    final pages = _buildPages(is16x24);
    if (_currentIndex >= pages.length) {
      _currentIndex = math.max(0, pages.length - 1);
      _targetIndex = _currentIndex;
    }
    final activePage = pages[_currentIndex];
    final ratioLabel = is16x24 ? '16:24' : '12:36';

    return Scaffold(
      backgroundColor: const Color(0xFF06070A),
      body: SafeArea(
        top: !isLandscapeDevice || _showHud,
        bottom: !isLandscapeDevice || _showHud,
        child: Stack(
          children: [
            // Soft studio spotlight backdrop
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.15),
                    radius: 0.95,
                    colors: [
                      const Color(0xFF1F2230).withOpacity(0.55),
                      const Color(0xFF06070A),
                    ],
                  ),
                ),
              ),
            ),

            // Interactive 3D Flipbook Stage
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final w = media.size.width;
                  final x = details.localPosition.dx;
                  if (_currentScale <= 1.05 && x < w * 0.22) {
                    _flipTo(_currentIndex - 1, pages.length);
                  } else if (_currentScale <= 1.05 && x > w * 0.78) {
                    _flipTo(_currentIndex + 1, pages.length);
                  } else {
                    setState(() => _showHud = !_showHud);
                  }
                },
                onDoubleTap: _toggleZoom,
                onHorizontalDragStart: _currentScale > 1.05 ? null : (_) => _dragAccumX = 0,
                onHorizontalDragUpdate: _currentScale > 1.05 ? null : (d) => _dragAccumX += d.delta.dx,
                onHorizontalDragEnd: _currentScale > 1.05
                    ? null
                    : (d) {
                        final vx = d.primaryVelocity ?? 0;
                        if (_dragAccumX < -38 || vx < -280) {
                          _flipTo(_currentIndex + 1, pages.length);
                        } else if (_dragAccumX > 38 || vx > 280) {
                          _flipTo(_currentIndex - 1, pages.length);
                        }
                      },
                child: InteractiveViewer(
                  transformationController: _zoomCtrl,
                  minScale: 1.0,
                  maxScale: 4.0,
                  panEnabled: _currentScale > 1.05,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: isLandscapeDevice ? 6 : 12,
                        vertical: _showHud ? (isLandscapeDevice ? 48 : 74) : (isLandscapeDevice ? 6 : 12),
                      ),
                      child: AspectRatio(
                        // Straight (portrait) -> 16:24 (2:3), Horizontal (landscape) -> 12:36 (3:1)!
                        aspectRatio: is16x24 ? (16 / 24) : (36 / 12),
                        child: _build3DStage(pages, is16x24),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Top Chrome Bar (tap center to hide for clean studio presentation)
            if (_showHud)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black.withOpacity(0.86), Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.project.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              '${activePage.title} • $ratioLabel${widget.project.isOfflineReady ? " • Offline" : ""}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: StudioColors.goldBright, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                      _ratioTogglePill(ratioLabel),
                      if (is16x24)
                        IconButton(
                          tooltip: _halfPageInPortrait ? 'Show whole spread' : 'Show half-page 16:24',
                          icon: Icon(
                            _halfPageInPortrait ? Icons.auto_stories_rounded : Icons.view_column_rounded,
                            color: StudioColors.goldBright,
                            size: 20,
                          ),
                          onPressed: () => setState(() => _halfPageInPortrait = !_halfPageInPortrait),
                        ),
                      IconButton(
                        tooltip: _landscapeLocked ? 'Unlock rotation' : 'Rotate to 12:36 Full View',
                        icon: Icon(
                          Icons.screen_rotation_rounded,
                          color: _landscapeLocked ? StudioColors.goldBright : Colors.white,
                          size: 20,
                        ),
                        onPressed: _toggleLandscapeLock,
                      ),
                    ],
                  ),
                ),
              ),

            // Bottom Controls & Scrubber
            if (_showHud)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black.withOpacity(0.90), Colors.transparent],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Previous Page',
                            onPressed: _currentIndex > 0 ? () => _flipTo(_currentIndex - 1, pages.length) : null,
                            icon: const Icon(Icons.chevron_left_rounded, color: StudioColors.goldBright, size: 30),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: StudioColors.goldBright,
                                inactiveTrackColor: Colors.white24,
                                thumbColor: StudioColors.goldBright,
                                trackHeight: 3,
                              ),
                              child: Slider(
                                value: _currentIndex.toDouble().clamp(0, math.max(0, pages.length - 1).toDouble()),
                                min: 0,
                                max: math.max(1, pages.length - 1).toDouble(),
                                divisions: math.max(1, pages.length - 1),
                                onChanged: (v) => _flipTo(v.round(), pages.length),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Next Page',
                            onPressed: _currentIndex < pages.length - 1
                                ? () => _flipTo(_currentIndex + 1, pages.length)
                                : null,
                            icon: const Icon(Icons.chevron_right_rounded, color: StudioColors.goldBright, size: 30),
                          ),
                        ],
                      ),
                      Text(
                        '${_currentIndex + 1} / ${pages.length}  •  ${activePage.subtitle}  •  Swipe or tap edges',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _ratioTogglePill(String ratioLabel) {
    return GestureDetector(
      onTap: () {
        setState(() {
          switch (_mode) {
            case FlipbookViewMode.auto:
              _mode = FlipbookViewMode.ratio16x24;
            case FlipbookViewMode.ratio16x24:
              _mode = FlipbookViewMode.ratio12x36;
            case FlipbookViewMode.ratio12x36:
              _mode = FlipbookViewMode.auto;
          }
        });
      },
      child: Container(
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: StudioColors.goldSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: StudioColors.goldBright.withOpacity(0.7)),
        ),
        child: Text(
          _mode == FlipbookViewMode.auto ? 'AUTO $ratioLabel' : ratioLabel,
          style: const TextStyle(color: StudioColors.goldBright, fontSize: 10.5, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _build3DStage(List<FlipbookPageItem> pages, bool is16x24) {
    final currentPage = pages[_currentIndex];
    if (!_isFlipping) {
      return _buildAlbumFrame(currentPage, is16x24, shadowFactor: 0);
    }

    final nextPage = pages[_targetIndex];
    return AnimatedBuilder(
      animation: _flipCtrl,
      builder: (_, __) {
        final t = Curves.easeInOutCubic.transform(_flipCtrl.value);
        final angle = t * math.pi; // 0 -> PI
        final pastHalf = t >= 0.5;
        final shownPage = pastHalf ? nextPage : currentPage;

        // Spine-centered 3D Y-axis perspective flip (realistic card/page turn!).
        final effectiveAngle = _flipDirection > 0
            ? (pastHalf ? -(math.pi - angle) : angle)
            : (pastHalf ? (math.pi - angle) : -angle);

        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..rotateY(effectiveAngle * 0.65);

        final shadowAlpha = math.sin(angle).clamp(0.0, 1.0);

        return Stack(
          fit: StackFit.expand,
          children: [
            // Underlying destination page revealed as the turning page sweeps away
            _buildAlbumFrame(nextPage, is16x24, shadowFactor: (1.0 - shadowAlpha) * 0.25),
            // Turning 3D page leaf
            Transform(
              alignment: _flipDirection > 0 ? Alignment.centerLeft : Alignment.centerRight,
              transform: matrix,
              child: _buildAlbumFrame(shownPage, is16x24, shadowFactor: shadowAlpha * 0.45),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAlbumFrame(FlipbookPageItem page, bool is16x24, {required double shadowFactor}) {
    final isCover = page.isCoverFront || page.isCoverBack;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF101218),
        borderRadius: BorderRadius.circular(isCover ? 10 : 4),
        border: Border.all(
          color: isCover ? StudioColors.gold.withOpacity(0.75) : Colors.white12,
          width: isCover ? 1.8 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.78),
            blurRadius: 28,
            spreadRadius: 2,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(isCover ? 9 : 3),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isCover && page.remoteUrl.isEmpty && page.localPath.isEmpty)
              _buildTextCover(page)
            else if (page.halfSlice != null)
              _buildHalfSpreadSlice(page)
            else
              _buildSmartImage(
                localPath: page.localPath,
                remoteUrl: page.remoteUrl,
                fit: isCover ? BoxFit.contain : BoxFit.contain,
                fallbackIcon: Icons.photo_album_outlined,
              ),

            // Center album spine crease shadow for 12:36 full spread!
            if (!isCover && !is16x24)
              IgnorePointer(
                child: Align(
                  alignment: Alignment.center,
                  child: Container(
                    width: 26,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.transparent,
                          Colors.black.withOpacity(0.45),
                          Colors.white.withOpacity(0.06),
                          Colors.black.withOpacity(0.45),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Dynamic curl shadow during 3D page turn
            if (shadowFactor > 0.01)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: _flipDirection > 0 ? Alignment.centerRight : Alignment.centerLeft,
                      end: _flipDirection > 0 ? Alignment.centerLeft : Alignment.centerRight,
                      colors: [
                        Colors.black.withOpacity(shadowFactor * 0.72),
                        Colors.transparent,
                        Colors.white.withOpacity(shadowFactor * 0.08),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Displays either Left Half (0) or Right Half (1) of a 12:36 spread cleanly inside the 16:24 portrait stage!
  Widget _buildHalfSpreadSlice(FlipbookPageItem page) {
    return Container(
      color: const Color(0xFF0A0C10),
      alignment: Alignment.center,
      child: ClipRect(
        child: Align(
          alignment: page.halfSlice == 0 ? Alignment.centerLeft : Alignment.centerRight,
          widthFactor: 0.5,
          child: _buildSmartImage(
            localPath: page.localPath,
            remoteUrl: page.remoteUrl,
            fit: BoxFit.contain,
            fallbackIcon: Icons.broken_image_outlined,
          ),
        ),
      ),
    );
  }

  Widget _buildTextCover(FlipbookPageItem page) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF231D13), Color(0xFF0F1117), Color(0xFF1E1911)],
        ),
      ),
      padding: const EdgeInsets.all(24),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: StudioColors.gold.withOpacity(0.45)),
        ),
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.auto_stories_rounded, color: StudioColors.goldBright, size: 42),
            const SizedBox(height: 12),
            Text(
              widget.project.studio.toUpperCase(),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: StudioColors.goldBright,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 2.0,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              page.title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFFFF8E6),
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              page.subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFCBB67C), fontSize: 13),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: StudioColors.gold,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                page.isCoverBack ? 'TAP TO FLIP BACK' : 'SWIPE TO OPEN',
                style: const TextStyle(color: Color(0xFF141108), fontWeight: FontWeight.w900, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _buildSmartImage({
  required String localPath,
  required String remoteUrl,
  required BoxFit fit,
  required IconData fallbackIcon,
}) {
  if (localPath.isNotEmpty) {
    final f = File(localPath);
    if (f.existsSync()) {
      return Image.file(
        f,
        fit: fit,
        errorBuilder: (_, __, ___) => Center(
          child: Icon(fallbackIcon, color: StudioColors.textMuted, size: 36),
        ),
      );
    }
  }
  if (remoteUrl.isNotEmpty) {
    return Image.network(
      remoteUrl,
      fit: fit,
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return Center(
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: StudioColors.goldBright,
            value: progress.expectedTotalBytes != null
                ? progress.cumulativeBytesLoaded / progress.expectedTotalBytes!
                : null,
          ),
        );
      },
      errorBuilder: (_, __, ___) => Center(
        child: Icon(fallbackIcon, color: StudioColors.textMuted, size: 36),
      ),
    );
  }
  return Center(
    child: Icon(fallbackIcon, color: StudioColors.textMuted, size: 36),
  );
}
