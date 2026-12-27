import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/studio_models.dart';
import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/remote_thumb.dart';

enum ManualAiAlbumMode { aiAlbum, aiAlbum2, candid }

enum AiAlbum2SubMode { smartMatch, manualMaskFill }

/// Dedicated full-screen Mobile Manual AI Album workspace.
/// Includes:
///   - AI Album (manual 1-2-3 photo pick + large PSD placement)
///   - AI Album 2 (Sub-mode A: Smart Match, Sub-mode B: Manual Mask Fill)
///   - Candid (big half-sheet hero frame priority + Candid browser)
///   - Project selector, folder dropdowns, Quick Bar ([O]/[A]/Swap/Quote/Name/Font),
///     and PC launch triggers (Manual Auto Album, Design Library, One-Click Queue).
class ManualAiAlbumScreen extends StatefulWidget {
  const ManualAiAlbumScreen({
    super.key,
    required this.ctrl,
    this.isStandalonePage = false,
    this.initialMode = ManualAiAlbumMode.aiAlbum,
  });

  final StudioController ctrl;
  final bool isStandalonePage;
  final ManualAiAlbumMode initialMode;

  /// Opens this workspace as a full-screen dialog route over the shell.
  static Future<void> openFullScreen(
    BuildContext context,
    StudioController ctrl, {
    ManualAiAlbumMode initialMode = ManualAiAlbumMode.aiAlbum,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ManualAiAlbumScreen(
          ctrl: ctrl,
          isStandalonePage: true,
          initialMode: initialMode,
        ),
      ),
    );
  }

  @override
  State<ManualAiAlbumScreen> createState() => _ManualAiAlbumScreenState();
}

class _ManualAiAlbumScreenState extends State<ManualAiAlbumScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  late ManualAiAlbumMode _mode;
  AiAlbum2SubMode _subMode2 = AiAlbum2SubMode.smartMatch;
  int _mobilePane = 0; // 0 = Photos, 1 = PSDs, 2 = Actions/PC
  String _orientFilter = 'all'; // 'all', 'H', 'V', 'group'
  bool _landscape = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctrl = widget.ctrl;
      if (ctrl.config.isConfigured) {
        if (ctrl.projects.isEmpty) ctrl.loadProjects();
        if (ctrl.psds.isEmpty) ctrl.loadPsds();
        if (_mode == ManualAiAlbumMode.candid) {
          ctrl.loadPhotos(category: 'candid');
        } else if (ctrl.photos.isEmpty) {
          ctrl.loadPhotos(category: 'all');
        }
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    if (_landscape) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    super.dispose();
  }

  Future<void> _toggleLandscape() async {
    setState(() => _landscape = !_landscape);
    if (_landscape) {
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

  void _switchMode(ManualAiAlbumMode next) {
    if (_mode == next) return;
    setState(() => _mode = next);
    if (next == ManualAiAlbumMode.candid) {
      widget.ctrl.loadPhotos(category: 'candid');
    } else if (widget.ctrl.photoCategory == 'candid') {
      widget.ctrl.loadPhotos(category: 'all');
    }
  }

  bool get _effectiveManualMasks =>
      (_mode == ManualAiAlbumMode.aiAlbum2 && _subMode2 == AiAlbum2SubMode.manualMaskFill) ||
      widget.ctrl.useSelectedMasks;

  String get _effectiveAlbumModeKey {
    switch (_mode) {
      case ManualAiAlbumMode.aiAlbum:
        return 'ai_album';
      case ManualAiAlbumMode.aiAlbum2:
        return _subMode2 == AiAlbum2SubMode.smartMatch ? 'ai_album_2_smart' : 'ai_album_2_manual';
      case ManualAiAlbumMode.candid:
        return 'candid';
    }
  }

  Future<void> _runPlace() async {
    final ctrl = widget.ctrl;
    await ctrl.sendSelectedPhotosToPhotoshop(
      targetPsd: ctrl.selectedPsd,
      useSelectedMasksOverride: _effectiveManualMasks,
      allowOrientationFallbackOverride:
          _effectiveManualMasks ? true : ctrl.allowOrientationFallback,
      strictOrientationOverride:
          _effectiveManualMasks ? false : !ctrl.allowOrientationFallback,
      candidBigFrame: _mode == ManualAiAlbumMode.candid ? true : true,
      albumMode: _effectiveAlbumModeKey,
    );
  }

  void _openPsdZoom(PsdItem psd) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _FullPsdZoomDialog(
          ctrl: widget.ctrl,
          psd: psd,
          onPlace: _runPlace,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.ctrl,
      builder: (context, _) {
        final ctrl = widget.ctrl;
        final isWide = MediaQuery.of(context).size.width >= 700;

        final content = Column(
          children: [
            _buildTopModeAndProjectBar(ctrl),
            if (ctrl.statusBanner.isNotEmpty) _buildStatusStrip(ctrl),
            Expanded(
              child: isWide
                  ? Row(
                      children: [
                        Expanded(flex: 5, child: _buildPhotosPane(ctrl)),
                        const VerticalDivider(width: 1, color: StudioColors.borderGold),
                        Expanded(flex: 5, child: _buildPsdsPane(ctrl)),
                        const VerticalDivider(width: 1, color: StudioColors.border),
                        SizedBox(width: 240, child: _buildToolsPane(ctrl)),
                      ],
                    )
                  : Column(
                      children: [
                        _buildMobilePaneSwitcher(ctrl),
                        Expanded(
                          child: _mobilePane == 0
                              ? _buildPhotosPane(ctrl)
                              : (_mobilePane == 1
                                  ? _buildPsdsPane(ctrl)
                                  : _buildToolsPane(ctrl)),
                        ),
                      ],
                    ),
            ),
            _buildBottomDock(ctrl),
          ],
        );

        if (!widget.isStandalonePage) {
          return content;
        }

        return Scaffold(
          backgroundColor: StudioColors.bg,
          appBar: AppBar(
            backgroundColor: StudioColors.surface,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('MANUAL AI ALBUM', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                Text(
                  ctrl.status.connected
                      ? (ctrl.activeProject != null
                          ? '${ctrl.activeProject!.name} • ${ctrl.activeProject!.albumSize}'
                          : 'THAANVI PC • Online')
                      : 'PC Offline — Connect in Settings',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: ctrl.status.connected ? StudioColors.success : StudioColors.danger,
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: _landscape ? 'Portrait view' : 'Wide landscape view',
                onPressed: _toggleLandscape,
                icon: Icon(
                  Icons.screen_rotation_rounded,
                  color: _landscape ? StudioColors.goldBright : StudioColors.textPrimary,
                ),
              ),
              IconButton(
                tooltip: 'Refresh all',
                onPressed: () {
                  ctrl.loadProjects();
                  ctrl.loadPhotos(category: _mode == ManualAiAlbumMode.candid ? 'candid' : ctrl.photoCategory);
                  ctrl.loadPsds();
                },
                icon: const Icon(Icons.refresh, color: StudioColors.gold),
              ),
            ],
          ),
          body: SafeArea(child: content),
        );
      },
    );
  }

  Widget _buildTopModeAndProjectBar(StudioController ctrl) {
    final p = ctrl.activeProject;
    return Container(
      color: StudioColors.surface,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Mode switcher: AI Album | AI Album 2 | Candid
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _modeChip(ManualAiAlbumMode.aiAlbum, 'AI Album', Icons.auto_awesome_mosaic),
                const SizedBox(width: 6),
                _modeChip(ManualAiAlbumMode.aiAlbum2, 'AI Album 2', Icons.layers_rounded),
                const SizedBox(width: 6),
                _modeChip(ManualAiAlbumMode.candid, 'Candid', Icons.camera_alt_rounded),
                const SizedBox(width: 10),
                if (!widget.isStandalonePage)
                  ActionChip(
                    avatar: const Icon(Icons.open_in_full_rounded, size: 15, color: StudioColors.goldBright),
                    label: const Text('Full Screen', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    backgroundColor: StudioColors.goldSoft,
                    side: const BorderSide(color: StudioColors.borderGold),
                    onPressed: () => ManualAiAlbumScreen.openFullScreen(
                      context,
                      ctrl,
                      initialMode: _mode,
                    ),
                  ),
              ],
            ),
          ),
          // Sub-mode switcher for AI Album 2 (the 2 modes inside AI Album 2)
          if (_mode == ManualAiAlbumMode.aiAlbum2) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: StudioColors.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: StudioColors.borderGold),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _subModeButton(
                      selected: _subMode2 == AiAlbum2SubMode.smartMatch,
                      label: '2A • Smart Match',
                      subtitle: 'Auto V↔V / H↔H / Group',
                      onTap: () => setState(() => _subMode2 = AiAlbum2SubMode.smartMatch),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: _subModeButton(
                      selected: _subMode2 == AiAlbum2SubMode.manualMaskFill,
                      label: '2B • Manual Masks',
                      subtitle: 'Selected PS layers',
                      onTap: () => setState(() => _subMode2 = AiAlbum2SubMode.manualMaskFill),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          // Project selector row
          Row(
            children: [
              const Icon(Icons.folder_special_outlined, color: StudioColors.gold, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: ctrl.projects.isNotEmpty
                    ? DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          dropdownColor: StudioColors.surfaceElevated,
                          value: p != null && ctrl.projects.any((item) => item.id == p.id)
                              ? p.id
                              : ctrl.projects.first.id,
                          items: ctrl.projects
                              .map(
                                (item) => DropdownMenuItem(
                                  value: item.id,
                                  child: Text(
                                    '${item.name} • ${item.albumSize.isNotEmpty ? item.albumSize : "12x36"} (Sh ${item.currentSheet})',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (id) async {
                            if (id == null) return;
                            final found = ctrl.projects.firstWhere((e) => e.id == id);
                            await ctrl.selectProject(found);
                            ctrl.loadPhotos(
                              category: _mode == ManualAiAlbumMode.candid ? 'candid' : ctrl.photoCategory,
                              folder: found.photoFolder.isNotEmpty ? found.photoFolder : null,
                            );
                            ctrl.loadPsds(folder: found.psdFolder.isNotEmpty ? found.psdFolder : null);
                          },
                        ),
                      )
                    : Text(
                        p != null
                            ? '${p.name} • ${p.albumSize} • Sh ${p.currentSheet} • T:${p.traditionalCount} C:${p.candidCount}'
                            : 'No project loaded — tap Refresh',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: StudioColors.textSecondary, fontWeight: FontWeight.w600),
                      ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Load projects',
                onPressed: ctrl.loadingProjects ? null : () => ctrl.loadProjects(),
                icon: const Icon(Icons.sync, size: 18, color: StudioColors.gold),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusStrip(StudioController ctrl) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      color: ctrl.statusIsError
          ? StudioColors.dangerSoft
          : (ctrl.statusIsSuccess ? StudioColors.successSoft : StudioColors.surfaceElevated),
      child: Text(
        ctrl.statusBanner,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: ctrl.statusIsError
              ? StudioColors.danger
              : (ctrl.statusIsSuccess ? StudioColors.success : StudioColors.textSecondary),
        ),
      ),
    );
  }

  Widget _buildMobilePaneSwitcher(StudioController ctrl) {
    return Container(
      color: StudioColors.surfaceElevated,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          Expanded(child: _paneBtn(0, 'Photos (${ctrl.selectedPhotoIds.length})', Icons.photo_library_outlined)),
          const SizedBox(width: 6),
          Expanded(
            child: _paneBtn(
              1,
              ctrl.selectedPsd != null ? ctrl.selectedPsd!.filename : 'PSDs (${ctrl.psds.length})',
              Icons.style_outlined,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: _paneBtn(2, 'PC & Tools', Icons.tune_rounded)),
        ],
      ),
    );
  }

  Widget _paneBtn(int idx, String label, IconData icon) {
    final active = _mobilePane == idx;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _mobilePane = idx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: active ? StudioColors.gold : StudioColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? StudioColors.goldBright : StudioColors.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: active ? const Color(0xFF141108) : StudioColors.gold),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: active ? const Color(0xFF141108) : StudioColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotosPane(StudioController ctrl) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final tokens = query.split(RegExp(r'[\s,;]+')).where((s) => s.isNotEmpty).toList();
    final visible = ctrl.photos.where((p) {
      if (ctrl.isPhotoHidden(p) && !ctrl.showHiddenPhotos) return false;
      if (_mode == ManualAiAlbumMode.candid && !p.effectiveCandid) return false;
      if (_mode != ManualAiAlbumMode.candid && ctrl.photoCategory != 'all' && p.category != ctrl.photoCategory) {
        return false;
      }
      if (_orientFilter == 'H' && p.orientCode != 'H') return false;
      if (_orientFilter == 'V' && p.orientCode != 'V') return false;
      if (_orientFilter == 'group' && !p.effectiveGroup) return false;
      if (tokens.isEmpty) return true;
      final end = p.displayEnding.toLowerCase();
      final name = p.filename.toLowerCase();
      return tokens.any((t) => end.endsWith(t) || end == t || name.contains(t));
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (v) => ctrl.loadPhotos(search: v.trim()),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Search # (e.g. 7878, 7883)',
                        prefixIcon: const Icon(Icons.search, size: 18, color: StudioColors.gold),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  ctrl.loadPhotos(search: '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: 'Refresh photos',
                    onPressed: ctrl.loadingPhotos
                        ? null
                        : () => ctrl.loadPhotos(
                              category: _mode == ManualAiAlbumMode.candid ? 'candid' : ctrl.photoCategory,
                              search: _searchCtrl.text.trim(),
                            ),
                    icon: const Icon(Icons.refresh, size: 18, color: StudioColors.gold),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (_mode != ManualAiAlbumMode.candid) ...[
                      _catChip('all', 'All'),
                      const SizedBox(width: 4),
                      _catChip('traditional', 'Trad'),
                      const SizedBox(width: 4),
                      _catChip('candid', 'Candid'),
                      const SizedBox(width: 6),
                    ] else ...[
                      const StatusPill(
                        label: 'Candid Hero Big Frame Mode',
                        color: StudioColors.info,
                        icon: Icons.star_rounded,
                      ),
                      const SizedBox(width: 6),
                    ],
                    _orientChip('all', 'Any'),
                    const SizedBox(width: 4),
                    _orientChip('H', 'H'),
                    const SizedBox(width: 4),
                    _orientChip('V', 'V'),
                    const SizedBox(width: 4),
                    _orientChip('group', 'GRP'),
                    const SizedBox(width: 6),
                    FilterChip(
                      label: Text('Hidden (${ctrl.hiddenPhotosCount})', style: const TextStyle(fontSize: 11)),
                      selected: ctrl.showHiddenPhotos,
                      selectedColor: StudioColors.warning,
                      onSelected: (v) => ctrl.toggleShowHiddenPhotos(v),
                    ),
                  ],
                ),
              ),
              if (ctrl.photoFolders.isNotEmpty) ...[
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: ctrl.photoFolders.contains(ctrl.prefs.lastPhotoFolder)
                      ? ctrl.prefs.lastPhotoFolder
                      : ctrl.photoFolders.first,
                  isDense: true,
                  dropdownColor: StudioColors.surfaceElevated,
                  decoration: const InputDecoration(
                    labelText: 'Photo Folder',
                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: ctrl.photoFolders
                      .map((f) => DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))))
                      .toList(),
                  onChanged: (folder) {
                    if (folder != null) {
                      ctrl.loadPhotos(
                        folder: folder,
                        category: _mode == ManualAiAlbumMode.candid ? 'candid' : 'all',
                      );
                    }
                  },
                ),
              ],
            ],
          ),
        ),
        if (ctrl.photosError.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: ErrorBanner(message: ctrl.photosError, onRetry: () => ctrl.loadPhotos()),
          ),
        Expanded(
          child: visible.isEmpty
              ? EmptyStateBox(
                  icon: Icons.photo_library_outlined,
                  title: ctrl.loadingPhotos ? 'Loading Photos...' : 'No Photos Loaded',
                  message: _mode == ManualAiAlbumMode.candid
                      ? 'Load your Candid folder or refresh from PC.'
                      : 'Tap Refresh to browse photos from your PC.',
                  actionLabel: 'Load Photos',
                  onAction: () => ctrl.loadPhotos(
                    category: _mode == ManualAiAlbumMode.candid ? 'candid' : 'all',
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (_, idx) {
                    final photo = visible[idx];
                    final order = ctrl.selectionOrderOf(photo.id);
                    final selected = order > 0;
                    return GestureDetector(
                      onTap: () => ctrl.togglePhotoSelection(photo.id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          color: StudioColors.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected ? StudioColors.goldBright : StudioColors.border,
                            width: selected ? 2.4 : 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: ClipRRect(
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                                      child: RemoteThumb(api: ctrl.api, rawUrl: photo.thumbnailUrl),
                                    ),
                                  ),
                                  Positioned(
                                    top: 4,
                                    left: 4,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withOpacity(0.76),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        '${photo.effectiveCandid ? 'C' : 'T'}${photo.orientCode.isNotEmpty ? '·${photo.orientCode}' : ''}',
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                          color: photo.effectiveCandid ? StudioColors.info : StudioColors.goldBright,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (selected)
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: CircleAvatar(
                                        radius: 12,
                                        backgroundColor: StudioColors.goldBright,
                                        child: Text(
                                          '$order',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFF141108),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                              child: Text(
                                photo.displayEnding.isNotEmpty ? '#${photo.displayEnding}' : photo.filename,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: StudioColors.goldBright),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPsdsPane(StudioController ctrl) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(
                child: ctrl.psdFolders.isNotEmpty
                    ? DropdownButtonFormField<String>(
                        value: ctrl.psdFolders.contains(ctrl.prefs.lastPsdFolder)
                            ? ctrl.prefs.lastPsdFolder
                            : ctrl.psdFolders.first,
                        isDense: true,
                        dropdownColor: StudioColors.surfaceElevated,
                        decoration: const InputDecoration(
                          labelText: 'PSD Folder',
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        items: ctrl.psdFolders
                            .map((f) => DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))))
                            .toList(),
                        onChanged: (folder) {
                          if (folder != null) ctrl.loadPsds(folder: folder);
                        },
                      )
                    : const Text(
                        'Select Target PSD (tap preview to zoom)',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: StudioColors.goldBright),
                      ),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: 'Refresh PSDs',
                onPressed: ctrl.loadingPsds ? null : () => ctrl.loadPsds(),
                icon: const Icon(Icons.refresh, size: 18, color: StudioColors.gold),
              ),
            ],
          ),
        ),
        if (ctrl.psdsError.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: ErrorBanner(message: ctrl.psdsError, onRetry: () => ctrl.loadPsds()),
          ),
        Expanded(
          child: ctrl.psds.isEmpty
              ? EmptyStateBox(
                  icon: Icons.style_outlined,
                  title: ctrl.loadingPsds ? 'Loading PSDs...' : 'No PSDs Found',
                  message: 'Tap Refresh to load PSD templates from your PC.',
                  actionLabel: 'Load PSDs',
                  onAction: () => ctrl.loadPsds(),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                  itemCount: ctrl.psds.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final psd = ctrl.psds[idx];
                    final isSel = ctrl.selectedPsd?.id == psd.id;
                    return StudioCard(
                      padding: const EdgeInsets.all(6),
                      highlightGold: isSel,
                      onTap: () => ctrl.selectPsd(psd),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          GestureDetector(
                            onTap: () {
                              ctrl.selectPsd(psd);
                              _openPsdZoom(psd);
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                color: Colors.black,
                                child: AspectRatio(
                                  aspectRatio: 2.4,
                                  child: RemoteThumb(
                                    api: ctrl.api,
                                    rawUrl: psd.thumbnailUrl,
                                    fallbackIcon: Icons.style_outlined,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${psd.filename}${psd.frameCount > 0 ? ' • ${psd.frameCount} masks' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                                ),
                              ),
                              if (ctrl.selectedPhotoIds.isNotEmpty)
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                  ),
                                  onPressed: ctrl.isBusy('action_place_photos')
                                      ? null
                                      : () {
                                          ctrl.selectPsd(psd);
                                          _runPlace();
                                        },
                                  child: Text('Place ${ctrl.selectedPhotoIds.length}', style: const TextStyle(fontSize: 11)),
                                )
                              else
                                TextButton(
                                  onPressed: () => ctrl.openPsd(psd),
                                  child: const Text('Open', style: TextStyle(fontSize: 11.5)),
                                ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildToolsPane(StudioController ctrl) {
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        const SectionHeader(title: 'Masking Rules', subtitle: 'Fix skipped / non-black masks'),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeColor: StudioColors.goldBright,
          title: const Text('Use Selected PS Masks', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          subtitle: const Text('Place into active PS layer selection', style: TextStyle(fontSize: 10.5)),
          value: _effectiveManualMasks,
          onChanged: (v) {
            if (_mode == ManualAiAlbumMode.aiAlbum2) {
              setState(() => _subMode2 = v ? AiAlbum2SubMode.manualMaskFill : AiAlbum2SubMode.smartMatch);
            }
            ctrl.setPlacementOptions(selectedMasks: v);
          },
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeColor: StudioColors.goldBright,
          title: const Text('Allow Fit Fallback', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          subtitle: const Text('Place even if V/H differs', style: TextStyle(fontSize: 10.5)),
          value: ctrl.allowOrientationFallback,
          onChanged: (v) => ctrl.setPlacementOptions(allowFallback: v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeColor: StudioColors.goldBright,
          title: const Text('Strict Black Rect Only', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          subtitle: const Text('OFF for colored/grey placeholders', style: TextStyle(fontSize: 10.5)),
          value: ctrl.strictBlackRect,
          onChanged: (v) => ctrl.setPlacementOptions(strictBlack: v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeColor: StudioColors.success,
          title: const Text('Auto-Move → Finishing/', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          subtitle: const Text('Moves used photos to source folder/Finishing', style: TextStyle(fontSize: 10.5)),
          value: ctrl.autoMoveToFinishing,
          onChanged: (v) => ctrl.setPlacementOptions(moveToFinishing: v),
        ),
        if (ctrl.selectedPhotoIds.isNotEmpty)
          _toolButton(
            'Move ${ctrl.selectedPhotoIds.length} → Finishing/',
            Icons.drive_file_move_outlined,
            () => ctrl.moveSelectedToFinishing(),
          ),
        const Divider(height: 18),
        const SectionHeader(title: 'PC Studio Launch'),
        const SizedBox(height: 6),
        _toolButton('Manual Auto Album (PC)', Icons.auto_awesome_motion, () => ctrl.openManualAiAlbumOnPc(), gold: true),
        _toolButton('Design Library (PC)', Icons.library_books_outlined, () => ctrl.openDesignLibraryOnPc()),
        _toolButton('One-Click Queue (PC)', Icons.playlist_add_check_rounded, () => ctrl.openOneClickQueueOnPc()),
        const Divider(height: 18),
        const SectionHeader(title: 'PS Quick Bar ([O]/[A])'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _miniAction('[O] Open', () => ctrl.runQuickBarAction('oa_open_photos', '[O] Open SO')),
            _miniAction('[A] Apply', () => ctrl.runQuickBarAction('oa_apply_photos', '[A] Apply Photos')),
            _miniAction('Swap', () => ctrl.runQuickBarAction('oa_swap_photos', 'Swap Photos')),
            _miniAction('Quote', () => ctrl.runQuickBarAction('oa_quote_text', 'Quote Text')),
            _miniAction('Name', () => ctrl.runQuickBarAction('oa_name_text', 'Name Text')),
            _miniAction('Font', () => ctrl.runQuickBarAction('oa_random_font', 'Random Font')),
            _miniAction('Masks', () => ctrl.runStudioAction(
                  action: 'select_masks',
                  label: 'Select Masks',
                  params: {'strict_rect_black_mask': ctrl.strictBlackRect},
                  isPhotoshopEdit: true,
                )),
            _miniAction('Layers', () => ctrl.runStudioAction(action: 'show_layers', label: 'Show Layers')),
            _miniAction('Cutout', () => ctrl.runStudioAction(action: 'subject_cutout', label: 'Subject Cutout', isPhotoshopEdit: true)),
            _miniAction('Auto PSD', () => ctrl.runLegacyCommand('auto_psd', 'Auto PSD')),
            _miniAction('Build All', () => ctrl.runLegacyCommand('build_all', 'Build All Sheets')),
            _miniAction('Undo', () => ctrl.runLegacyCommand('undo', 'Undo')),
          ],
        ),
      ],
    );
  }

  Widget _buildBottomDock(StudioController ctrl) {
    final count = ctrl.selectedPhotoIds.length;
    final modeTitle = _mode == ManualAiAlbumMode.candid
        ? 'Candid Hero'
        : (_effectiveManualMasks ? 'Manual Masks' : (_mode == ManualAiAlbumMode.aiAlbum2 ? 'AI Album 2A' : 'AI Album'));

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: const BoxDecoration(
        color: StudioColors.surfaceElevated,
        border: Border(top: BorderSide(color: StudioColors.borderGold)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$modeTitle • $count selected',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: StudioColors.goldBright),
                ),
                Text(
                  ctrl.selectedPsd != null
                      ? 'PSD: ${ctrl.selectedPsd!.filename}'
                      : (_effectiveManualMasks ? 'Active Photoshop selection' : 'Pick a PSD or use active PS doc'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: StudioColors.textSecondary),
                ),
              ],
            ),
          ),
          if (count > 0) ...[
            TextButton(
              onPressed: ctrl.clearPhotoSelection,
              child: const Text('Clear', style: TextStyle(fontSize: 11.5)),
            ),
            const SizedBox(width: 4),
          ],
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
            onPressed: ctrl.isBusy('action_save')
                ? null
                : () => ctrl.saveAndClosePsd(targetPsd: ctrl.selectedPsd),
            icon: const Icon(Icons.save_alt, size: 16),
            label: const Text('Save', style: TextStyle(fontSize: 12)),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10)),
            onPressed: count == 0 || ctrl.isBusy('action_place_photos') ? null : _runPlace,
            icon: const Icon(Icons.layers, size: 17),
            label: Text(count > 0 ? 'Place $count' : 'Place', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _modeChip(ManualAiAlbumMode m, String label, IconData icon) {
    final selected = _mode == m;
    return ChoiceChip(
      avatar: Icon(icon, size: 15, color: selected ? const Color(0xFF141108) : StudioColors.gold),
      label: Text(label),
      selected: selected,
      selectedColor: StudioColors.gold,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        color: selected ? const Color(0xFF141108) : StudioColors.textPrimary,
      ),
      onSelected: (_) => _switchMode(m),
    );
  }

  Widget _subModeButton({
    required bool selected,
    required String label,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? StudioColors.gold : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: selected ? const Color(0xFF141108) : StudioColors.textPrimary,
              ),
            ),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 9.5,
                color: selected ? const Color(0xFF2B230B) : StudioColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _catChip(String val, String label) {
    final sel = widget.ctrl.photoCategory == val;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 11)),
      selected: sel,
      selectedColor: StudioColors.gold,
      labelStyle: TextStyle(color: sel ? const Color(0xFF141108) : StudioColors.textPrimary, fontWeight: FontWeight.w700),
      onSelected: (_) => widget.ctrl.loadPhotos(category: val),
    );
  }

  Widget _orientChip(String val, String label) {
    final sel = _orientFilter == val;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 10.5)),
      selected: sel,
      selectedColor: StudioColors.info,
      labelStyle: TextStyle(color: sel ? const Color(0xFF07131A) : StudioColors.textPrimary, fontWeight: FontWeight.w800),
      onSelected: (_) => setState(() => _orientFilter = val),
    );
  }

  Widget _toolButton(String label, IconData icon, VoidCallback onTap, {bool gold = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        width: double.infinity,
        child: gold
            ? FilledButton.icon(onPressed: onTap, icon: Icon(icon, size: 16), label: Text(label, style: const TextStyle(fontSize: 11.5)))
            : OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 16), label: Text(label, style: const TextStyle(fontSize: 11.5))),
      ),
    );
  }

  Widget _miniAction(String label, VoidCallback onTap) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
      backgroundColor: StudioColors.surfaceElevated,
      side: const BorderSide(color: StudioColors.border),
      onPressed: onTap,
    );
  }
}

class _FullPsdZoomDialog extends StatefulWidget {
  const _FullPsdZoomDialog({
    required this.ctrl,
    required this.psd,
    required this.onPlace,
  });

  final StudioController ctrl;
  final PsdItem psd;
  final Future<void> Function() onPlace;

  @override
  State<_FullPsdZoomDialog> createState() => _FullPsdZoomDialogState();
}

class _FullPsdZoomDialogState extends State<_FullPsdZoomDialog> {
  final TransformationController _tx = TransformationController();

  @override
  void dispose() {
    _tx.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(widget.psd.filename, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Reset zoom',
            onPressed: () => _tx.value = Matrix4.identity(),
            icon: const Icon(Icons.fit_screen_rounded, color: StudioColors.gold),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              transformationController: _tx,
              minScale: 1.0,
              maxScale: 5.0,
              child: Center(
                child: SizedBox(
                  width: double.infinity,
                  height: double.infinity,
                  child: RemoteThumb(
                    api: widget.ctrl.api,
                    rawUrl: widget.psd.thumbnailUrl,
                    fallbackIcon: Icons.style_outlined,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              color: StudioColors.surface,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: widget.ctrl.selectedPhotoIds.isEmpty
                          ? () => widget.ctrl.openPsd(widget.psd)
                          : () async {
                              await widget.onPlace();
                              if (mounted) Navigator.of(context).pop();
                            },
                      icon: const Icon(Icons.layers),
                      label: Text(
                        widget.ctrl.selectedPhotoIds.isEmpty
                            ? 'Open PSD'
                            : 'Place ${widget.ctrl.selectedPhotoIds.length} Here',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => widget.ctrl.saveAndClosePsd(targetPsd: widget.psd),
                    icon: const Icon(Icons.save_alt, size: 17),
                    label: const Text('Save'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
