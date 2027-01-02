import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/studio_models.dart';
import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/remote_thumb.dart';

class PsdBrowserScreen extends StatefulWidget {
  const PsdBrowserScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<PsdBrowserScreen> createState() => _PsdBrowserScreenState();
}

class _PsdBrowserScreenState extends State<PsdBrowserScreen> {
  bool _largeView = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.ctrl.config.isConfigured && widget.ctrl.psds.isEmpty) {
        widget.ctrl.loadPsds();
      }
    });
  }

  void _openFullView(PsdItem psd) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _PsdFullPreviewPage(ctrl: widget.ctrl, psd: psd),
      ),
    );
  }

  String _orderSummary(StudioController ctrl) {
    final list = ctrl.selectedPhotos;
    if (list.isEmpty) return '';
    final preview = list
        .take(5)
        .toList()
        .asMap()
        .entries
        .map((e) => '${e.key + 1}:#${e.value.displayEnding.isNotEmpty ? e.value.displayEnding : e.value.filename}')
        .join(' → ');
    return list.length > 5 ? '$preview → +${list.length - 5} more' : preview;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final selected = ctrl.selectedPsd;
    final photoCount = ctrl.selectedPhotoIds.length;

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
                    child: SectionHeader(
                      title: 'PSD Browser & Full Preview',
                      subtitle: 'Tap any PSD image for full-screen zoom to count masks clearly',
                    ),
                  ),
                  IconButton(
                    tooltip: _largeView ? 'Compact list view' : 'Large spread view',
                    onPressed: () => setState(() => _largeView = !_largeView),
                    icon: Icon(
                      _largeView ? Icons.view_list_rounded : Icons.view_agenda_rounded,
                      color: StudioColors.goldBright,
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Refresh PSDs',
                    onPressed: ctrl.loadingPsds ? null : () => ctrl.loadPsds(),
                    icon: ctrl.loadingPsds
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.gold),
                          )
                        : const Icon(Icons.refresh, color: StudioColors.gold),
                  ),
                ],
              ),
              if (ctrl.psdFolders.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: ctrl.psdFolders.contains(ctrl.prefs.lastPsdFolder)
                      ? ctrl.prefs.lastPsdFolder
                      : ctrl.psdFolders.first,
                  dropdownColor: StudioColors.surfaceElevated,
                  decoration: const InputDecoration(
                    labelText: 'PSD Template Folder',
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  items: ctrl.psdFolders
                      .map((f) => DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (folder) {
                    if (folder != null) ctrl.loadPsds(folder: folder);
                  },
                ),
              ],
              if (photoCount > 0) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: StudioColors.goldSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: StudioColors.borderGold),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.looks_one_rounded, size: 17, color: StudioColors.goldBright),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '$photoCount photo(s) queued in exact order — tap "Place $photoCount" on your chosen PSD',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: StudioColors.goldBright,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _orderSummary(ctrl),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: StudioColors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (ctrl.psdsError.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: ErrorBanner(
              message: ctrl.psdsError,
              onRetry: () => ctrl.loadPsds(),
              onOpenSettings: () => ctrl.selectSection(StudioSection.settings),
            ),
          ),
        Expanded(
          child: ctrl.psds.isEmpty
              ? EmptyStateBox(
                  icon: Icons.style_outlined,
                  title: ctrl.loadingPsds ? 'Loading PSD Templates...' : 'No PSD Templates Found',
                  message: ctrl.psdsError.isNotEmpty
                      ? 'Connect to a PC server supporting GET /api/psd.'
                      : 'Tap Refresh to load PSD templates from your Studio PC.',
                  actionLabel: 'Refresh PSDs',
                  onAction: () => ctrl.loadPsds(),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                  itemCount: ctrl.psds.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (_, idx) {
                    final psd = ctrl.psds[idx];
                    final isSelected = selected?.id == psd.id;
                    return _largeView
                        ? _buildLargePsdCard(ctrl, psd, isSelected, photoCount)
                        : _buildCompactPsdCard(ctrl, psd, isSelected, photoCount);
                  },
                ),
        ),
        // Bottom action bar
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          decoration: const BoxDecoration(
            color: StudioColors.surfaceElevated,
            border: Border(top: BorderSide(color: StudioColors.borderGold)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (photoCount > 0) ...[
                  FilledButton.icon(
                    onPressed: (selected == null && !ctrl.useSelectedMasks) || ctrl.isBusy('action_place_photos')
                        ? null
                        : () => ctrl.sendSelectedPhotosToPhotoshop(targetPsd: selected),
                    icon: const Icon(Icons.layers, size: 18),
                    label: Text(ctrl.useSelectedMasks ? 'Fill $photoCount Masks' : 'Place $photoCount Here'),
                  ),
                  const SizedBox(width: 8),
                ],
                FilterChip(
                  label: const Text('Manual Masks', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  selected: ctrl.useSelectedMasks,
                  selectedColor: StudioColors.gold,
                  labelStyle: TextStyle(
                    color: ctrl.useSelectedMasks ? const Color(0xFF141108) : StudioColors.textPrimary,
                  ),
                  onSelected: (v) => ctrl.setPlacementOptions(selectedMasks: v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Fit Fallback', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  selected: ctrl.allowOrientationFallback,
                  selectedColor: StudioColors.info,
                  labelStyle: TextStyle(
                    color: ctrl.allowOrientationFallback ? const Color(0xFF07131A) : StudioColors.textPrimary,
                  ),
                  onSelected: (v) => ctrl.setPlacementOptions(allowFallback: v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Auto Finishing', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                  selected: ctrl.autoMoveToFinishing,
                  selectedColor: StudioColors.success,
                  labelStyle: TextStyle(
                    color: ctrl.autoMoveToFinishing ? const Color(0xFF052014) : StudioColors.textPrimary,
                  ),
                  onSelected: (v) => ctrl.setPlacementOptions(moveToFinishing: v),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: selected == null || ctrl.isBusy('action_open_psd')
                      ? null
                      : () => ctrl.openPsd(selected),
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Open PSD'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: selected == null ? null : () => _openFullView(selected),
                  icon: const Icon(Icons.fullscreen_rounded, size: 18),
                  label: const Text('Full View'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: ctrl.isBusy('action_save')
                      ? null
                      : () => ctrl.saveAndClosePsd(targetPsd: selected),
                  icon: const Icon(Icons.save_alt_rounded, size: 18),
                  label: const Text('Save & Close'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: ctrl.isBusy('action_select_masks')
                      ? null
                      : () => ctrl.runStudioAction(
                            action: 'select_masks',
                            label: 'Select Masks',
                            params: {
                              if (selected != null) ...{
                                'psd': selected.path,
                                'psd_path': selected.path,
                                'path': selected.path,
                              },
                              'exclude_non_frame_layers': true,
                              'strict_rect_black_mask': ctrl.strictBlackRect,
                            },
                            isPhotoshopEdit: true,
                          ),
                  icon: const Icon(Icons.select_all, size: 18),
                  label: const Text('Masks'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => ctrl.runStudioAction(
                    action: 'show_layers',
                    label: 'Show Layers Panel',
                  ),
                  icon: const Icon(Icons.layers_outlined, size: 18),
                  label: const Text('Layers'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLargePsdCard(StudioController ctrl, PsdItem psd, bool isSelected, int photoCount) {
    return StudioCard(
      padding: const EdgeInsets.all(8),
      highlightGold: isSelected,
      onTap: () => ctrl.selectPsd(psd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: () {
              ctrl.selectPsd(psd);
              _openFullView(psd);
            },
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                children: [
                  Container(
                    color: Colors.black,
                    width: double.infinity,
                    child: AspectRatio(
                      aspectRatio: 2.35,
                      child: RemoteThumb(
                        api: ctrl.api,
                        rawUrl: psd.thumbnailUrl,
                        fallbackIcon: Icons.style_outlined,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: StudioColors.borderGold),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.zoom_in_rounded, size: 14, color: StudioColors.goldBright),
                          SizedBox(width: 4),
                          Text(
                            'Full View',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: StudioColors.goldBright),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (isSelected)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: StudioColors.success,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'SELECTED',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.black),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        psd.filename,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (psd.albumSize.isNotEmpty)
                            StatusPill(label: psd.albumSize, color: StudioColors.gold),
                          if (psd.frameCount > 0)
                            StatusPill(label: '${psd.frameCount} masks', color: StudioColors.info)
                          else
                            const StatusPill(label: 'PSD', color: StudioColors.info),
                          if (psd.folder.isNotEmpty)
                            StatusPill(label: psd.folder, color: StudioColors.textSecondary),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (photoCount > 0)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    onPressed: ctrl.isBusy('action_place_photos')
                        ? null
                        : () => ctrl.sendSelectedPhotosToPhotoshop(targetPsd: psd),
                    icon: const Icon(Icons.layers, size: 17),
                    label: Text('Place $photoCount'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: ctrl.isBusy('action_open_psd') ? null : () => ctrl.openPsd(psd),
                    icon: const Icon(Icons.open_in_new, size: 17),
                    label: const Text('Open'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactPsdCard(StudioController ctrl, PsdItem psd, bool isSelected, int photoCount) {
    return StudioCard(
      highlightGold: isSelected,
      onTap: () => ctrl.selectPsd(psd),
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              ctrl.selectPsd(psd);
              _openFullView(psd);
            },
            child: SizedBox(
              width: 112,
              height: 66,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: RemoteThumb(
                  api: ctrl.api,
                  rawUrl: psd.thumbnailUrl,
                  fallbackIcon: Icons.style_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  psd.filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (psd.albumSize.isNotEmpty)
                      StatusPill(label: psd.albumSize, color: StudioColors.gold),
                    if (psd.frameCount > 0)
                      StatusPill(label: '${psd.frameCount} masks', color: StudioColors.info)
                    else
                      const StatusPill(label: 'PSD', color: StudioColors.info),
                  ],
                ),
              ],
            ),
          ),
          if (photoCount > 0) ...[
            FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                minimumSize: Size.zero,
              ),
              onPressed: ctrl.isBusy('action_place_photos')
                  ? null
                  : () => ctrl.sendSelectedPhotosToPhotoshop(targetPsd: psd),
              child: Text('Place $photoCount', style: const TextStyle(fontSize: 11.5)),
            ),
          ] else
            IconButton(
              tooltip: 'Full view',
              onPressed: () => _openFullView(psd),
              icon: const Icon(Icons.fullscreen_rounded, color: StudioColors.gold),
            ),
        ],
      ),
    );
  }
}

/// Edge-to-edge full-screen zoomable PSD preview page so users can inspect every mask clearly.
class _PsdFullPreviewPage extends StatefulWidget {
  const _PsdFullPreviewPage({required this.ctrl, required this.psd});

  final StudioController ctrl;
  final PsdItem psd;

  @override
  State<_PsdFullPreviewPage> createState() => _PsdFullPreviewPageState();
}

class _PsdFullPreviewPageState extends State<_PsdFullPreviewPage> {
  final TransformationController _transform = TransformationController();
  bool _landscape = false;

  @override
  void dispose() {
    _transform.dispose();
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

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final psd = widget.psd;
    return AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final photoCount = ctrl.selectedPhotoIds.length;
        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(psd.filename, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                Text(
                  '${psd.albumSize.isNotEmpty ? psd.albumSize : "PSD"}'
                  '${psd.frameCount > 0 ? " • ${psd.frameCount} masks" : ""}'
                  '${psd.folder.isNotEmpty ? " • ${psd.folder}" : ""}',
                  style: const TextStyle(fontSize: 11, color: StudioColors.textSecondary),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Rotate landscape',
                onPressed: _toggleLandscape,
                icon: Icon(
                  Icons.screen_rotation_rounded,
                  color: _landscape ? StudioColors.goldBright : StudioColors.textPrimary,
                ),
              ),
              IconButton(
                tooltip: 'Reset zoom',
                onPressed: () => _transform.value = Matrix4.identity(),
                icon: const Icon(Icons.fit_screen_rounded, color: StudioColors.gold),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  transformationController: _transform,
                  minScale: 1.0,
                  maxScale: 5.0,
                  child: Center(
                    child: SizedBox(
                      width: double.infinity,
                      height: double.infinity,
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
              Container(
                color: StudioColors.surface,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      if (photoCount > 0) ...[
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: ctrl.isBusy('action_place_photos')
                                ? null
                                : () async {
                                    final ok = await ctrl.sendSelectedPhotosToPhotoshop(targetPsd: psd);
                                    if (ok && mounted) Navigator.of(context).pop();
                                  },
                            icon: const Icon(Icons.layers),
                            label: Text('Place $photoCount Here'),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else ...[
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: ctrl.isBusy('action_open_psd')
                                ? null
                                : () {
                                    ctrl.openPsd(psd);
                                    Navigator.of(context).pop();
                                  },
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('Open PSD'),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      OutlinedButton.icon(
                        onPressed: ctrl.isBusy('action_save')
                            ? null
                            : () => ctrl.saveAndClosePsd(targetPsd: psd),
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        label: const Text('Save & Close'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
