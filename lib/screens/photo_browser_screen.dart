import 'package:flutter/material.dart';

import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';
import '../widgets/remote_thumb.dart';

class PhotoBrowserScreen extends StatefulWidget {
  const PhotoBrowserScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<PhotoBrowserScreen> createState() => _PhotoBrowserScreenState();
}

class _PhotoBrowserScreenState extends State<PhotoBrowserScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _orientFilter = 'all'; // 'all', 'H', 'V', 'group'

  @override
  void initState() {
    super.initState();
    _searchCtrl.text = widget.ctrl.photoSearch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.ctrl.config.isConfigured && widget.ctrl.photos.isEmpty) {
        widget.ctrl.loadPhotos();
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final query = _searchCtrl.text.trim().toLowerCase();
    final tokens = query
        .split(RegExp(r'[\s,;]+'))
        .where((s) => s.isNotEmpty)
        .toList();

    final hiddenCountTotal = ctrl.hiddenPhotosCount;
    final visible = ctrl.photos.where((p) {
      final hidden = ctrl.isPhotoHidden(p);
      if (hidden && !ctrl.showHiddenPhotos) {
        return false;
      }
      if (ctrl.photoCategory != 'all' && p.category != ctrl.photoCategory) {
        return false;
      }
      if (_orientFilter == 'H' && p.orientCode != 'H') {
        return false;
      }
      if (_orientFilter == 'V' && p.orientCode != 'V') {
        return false;
      }
      if (_orientFilter == 'group' && !p.effectiveGroup) {
        return false;
      }
      if (tokens.isEmpty) return true;
      final end = p.displayEnding.toLowerCase();
      final name = p.filename.toLowerCase();
      return tokens.any((t) => end.endsWith(t) || end == t || name.contains(t));
    }).toList();

    final wide = MediaQuery.of(context).size.width >= 600;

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
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      keyboardType: TextInputType.text,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (v) => ctrl.loadPhotos(search: v.trim()),
                      decoration: InputDecoration(
                        hintText: 'Ending number search (e.g. 7878, 7883, 7890)',
                        prefixIcon: const Icon(Icons.search, color: StudioColors.gold),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  ctrl.loadPhotos(search: '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Refresh photos',
                    onPressed: ctrl.loadingPhotos ? null : () => ctrl.loadPhotos(search: _searchCtrl.text.trim()),
                    icon: ctrl.loadingPhotos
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
                    _catChip('all', 'All'),
                    const SizedBox(width: 6),
                    _catChip('traditional', 'Traditional'),
                    const SizedBox(width: 6),
                    _catChip('candid', 'Candid'),
                    const SizedBox(width: 8),
                    _orientChip('all', 'Any'),
                    const SizedBox(width: 5),
                    _orientChip('H', 'H • Horiz'),
                    const SizedBox(width: 5),
                    _orientChip('V', 'V • Vert'),
                    const SizedBox(width: 5),
                    _orientChip('group', 'Group'),
                    const SizedBox(width: 8),
                    FilterChip(
                      avatar: Icon(
                        ctrl.showHiddenPhotos ? Icons.visibility : Icons.visibility_off,
                        size: 16,
                        color: ctrl.showHiddenPhotos ? const Color(0xFF141108) : StudioColors.textSecondary,
                      ),
                      label: Text('Hidden ($hiddenCountTotal)'),
                      selected: ctrl.showHiddenPhotos,
                      selectedColor: StudioColors.warning,
                      labelStyle: TextStyle(
                        color: ctrl.showHiddenPhotos ? const Color(0xFF141108) : StudioColors.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                      onSelected: (val) => ctrl.toggleShowHiddenPhotos(val),
                    ),
                    if (ctrl.showHiddenPhotos && hiddenCountTotal > 0) ...[
                      const SizedBox(width: 6),
                      TextButton.icon(
                        onPressed: () async {
                          final ok = await showStudioConfirmDialog(
                            context,
                            title: 'Unhide All Used Photos?',
                            message: 'Restore all $hiddenCountTotal hidden/used photo(s) back into the browser?',
                            confirmLabel: 'Unhide All',
                          );
                          if (ok) ctrl.unhideAllPhotos();
                        },
                        icon: const Icon(Icons.restore, size: 16),
                        label: const Text('Unhide All'),
                      ),
                    ],
                    const SizedBox(width: 8),
                    StatusPill(
                      label: '${ctrl.selectedPhotoIds.length} Selected',
                      color: ctrl.selectedPhotoIds.isNotEmpty ? StudioColors.goldBright : StudioColors.textMuted,
                    ),
                    if (ctrl.selectedPhotoIds.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed: ctrl.clearPhotoSelection,
                        child: const Text('Clear'),
                      ),
                    ],
                  ],
                ),
              ),
              if (ctrl.photoFolders.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: ctrl.photoFolders.contains(ctrl.prefs.lastPhotoFolder)
                      ? ctrl.prefs.lastPhotoFolder
                      : ctrl.photoFolders.first,
                  dropdownColor: StudioColors.surfaceElevated,
                  decoration: const InputDecoration(
                    labelText: 'Permitted PC Folder',
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  items: ctrl.photoFolders
                      .map((f) => DropdownMenuItem(value: f, child: Text(f, overflow: TextOverflow.ellipsis)))
                      .toList(),
                  onChanged: (folder) {
                    if (folder != null) ctrl.loadPhotos(folder: folder);
                  },
                ),
              ],
            ],
          ),
        ),
        if (ctrl.photosError.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: ErrorBanner(
              message: ctrl.photosError,
              onRetry: () => ctrl.loadPhotos(),
              onOpenSettings: () => ctrl.selectSection(StudioSection.settings),
            ),
          ),
        Expanded(
          child: visible.isEmpty
              ? EmptyStateBox(
                  icon: Icons.photo_library_outlined,
                  title: ctrl.loadingPhotos
                      ? 'Loading Photos...'
                      : (hiddenCountTotal > 0 && !ctrl.showHiddenPhotos
                          ? 'All Matching Photos Are Hidden (Used)'
                          : 'No Photos Found'),
                  message: ctrl.photosError.isNotEmpty
                      ? 'Fix the PC connection or endpoint above to browse photos.'
                      : (hiddenCountTotal > 0 && !ctrl.showHiddenPhotos
                          ? 'Tap the "Hidden ($hiddenCountTotal)" toggle above to show used photos again.'
                          : 'Tap Refresh to load photos from GET /api/photos, or adjust your search filter.'),
                  actionLabel: hiddenCountTotal > 0 && !ctrl.showHiddenPhotos ? 'Show Hidden' : 'Refresh Photos',
                  onAction: () => hiddenCountTotal > 0 && !ctrl.showHiddenPhotos
                      ? ctrl.toggleShowHiddenPhotos(true)
                      : ctrl.loadPhotos(),
                )
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: wide ? 4 : 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 0.74,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (_, idx) {
                    final photo = visible[idx];
                    final order = ctrl.selectionOrderOf(photo.id);
                    final selected = order > 0;
                    final isHidden = ctrl.isPhotoHidden(photo);

                    return Opacity(
                      opacity: isHidden && !selected ? 0.55 : 1.0,
                      child: GestureDetector(
                        onTap: () => ctrl.togglePhotoSelection(photo.id),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          decoration: BoxDecoration(
                            color: StudioColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? StudioColors.goldBright
                                  : (isHidden ? StudioColors.warning : StudioColors.border),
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
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                                        child: RemoteThumb(
                                          api: ctrl.api,
                                          rawUrl: photo.thumbnailUrl,
                                          fallbackIcon: Icons.photo_outlined,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 6,
                                      left: 6,
                                      child: Wrap(
                                        spacing: 3,
                                        runSpacing: 3,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.black.withOpacity(0.78),
                                              borderRadius: BorderRadius.circular(5),
                                            ),
                                            child: Text(
                                              photo.effectiveCandid ? 'C' : 'T',
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w900,
                                                color: photo.effectiveCandid
                                                    ? StudioColors.info
                                                    : StudioColors.goldBright,
                                              ),
                                            ),
                                          ),
                                          if (photo.orientCode.isNotEmpty)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: photo.orientCode == 'V'
                                                    ? const Color(0xFF7C3AED).withOpacity(0.88)
                                                    : (photo.orientCode == 'H'
                                                        ? const Color(0xFF0284C7).withOpacity(0.88)
                                                        : Colors.black.withOpacity(0.78)),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                photo.orientCode == 'S' ? 'SQ' : photo.orientCode,
                                                style: const TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w900,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          if (photo.effectiveGroup)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF059669).withOpacity(0.9),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: const Text(
                                                'GRP',
                                                style: TextStyle(
                                                  fontSize: 8,
                                                  fontWeight: FontWeight.w900,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (isHidden)
                                      Positioned(
                                        bottom: 4,
                                        left: 4,
                                        child: InkWell(
                                          onTap: () => ctrl.unhidePhoto(photo),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: StudioColors.warning,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'USED • Unhide',
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w900,
                                                color: Colors.black,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    // Numbered priority order badge (1, 2, 3, 4...)
                                    Positioned(
                                      top: 6,
                                      right: 6,
                                      child: Container(
                                        width: 26,
                                        height: 26,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: selected
                                              ? StudioColors.goldBright
                                              : Colors.black.withOpacity(0.65),
                                          border: Border.all(
                                            color: selected ? Colors.black : Colors.white70,
                                            width: 1.4,
                                          ),
                                        ),
                                        child: selected
                                            ? Text(
                                                '$order',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w900,
                                                  color: Color(0xFF141108),
                                                ),
                                              )
                                            : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      photo.displayEnding.isNotEmpty ? '#${photo.displayEnding}' : photo.filename,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: StudioColors.goldBright,
                                      ),
                                    ),
                                    Text(
                                      photo.filename,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10, color: StudioColors.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        // Bottom action bar for sending selected photos in exact priority order
        if (ctrl.selectedPhotoIds.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            decoration: const BoxDecoration(
              color: StudioColors.surfaceElevated,
              border: Border(top: BorderSide(color: StudioColors.borderGold)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${ctrl.selectedPhotoIds.length} photo(s) • ${ctrl.useSelectedMasks ? 'Manual PS Masks' : 'Auto Rect Masks'}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
                Text(
                  ctrl.selectedPsd != null
                      ? 'Target PSD: ${ctrl.selectedPsd!.filename}'
                      : 'Tap "Pick PSD" or "AI Album" to choose template',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: StudioColors.textSecondary),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: ctrl.isBusy('action_move_to_finishing')
                            ? null
                            : () => ctrl.moveSelectedToFinishing(),
                        icon: const Icon(Icons.drive_file_move_outlined, size: 16),
                        label: const Text('→ Finishing'),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        onPressed: () => ctrl.selectSection(StudioSection.manualAiAlbum),
                        icon: const Icon(Icons.auto_awesome_mosaic, size: 16),
                        label: const Text('AI Album'),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        onPressed: () => ctrl.selectSection(StudioSection.psdBrowser),
                        icon: const Icon(Icons.style_outlined, size: 17),
                        label: const Text('Pick PSD'),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        onPressed: ctrl.isBusy('action_place_photos')
                            ? null
                            : () => ctrl.sendSelectedPhotosToPhotoshop(),
                        icon: const Icon(Icons.layers, size: 17),
                        label: const Text('Place'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _catChip(String value, String label) {
    final selected = widget.ctrl.photoCategory == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: StudioColors.gold,
      labelStyle: TextStyle(
        color: selected ? const Color(0xFF141108) : StudioColors.textPrimary,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
      onSelected: (_) => widget.ctrl.loadPhotos(category: value),
    );
  }

  Widget _orientChip(String value, String label) {
    final selected = _orientFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: StudioColors.info,
      labelStyle: TextStyle(
        color: selected ? const Color(0xFF07131A) : StudioColors.textPrimary,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
      onSelected: (_) => setState(() => _orientFilter = value),
    );
  }
}
