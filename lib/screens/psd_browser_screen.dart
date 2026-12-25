import 'package:flutter/material.dart';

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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.ctrl.config.isConfigured && widget.ctrl.psds.isEmpty) {
        widget.ctrl.loadPsds();
      }
    });
  }

  void _showPreview(PsdItem psd) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: StudioColors.surfaceElevated,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                child: RemoteThumb(
                  api: widget.ctrl.api,
                  rawUrl: psd.thumbnailUrl,
                  fallbackIcon: Icons.style_outlined,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(psd.filename, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 4),
                  Text(
                    'Size: ${psd.albumSize.isEmpty ? "—" : psd.albumSize} • Frames: ${psd.frameCount} • Folder: ${psd.folder.isEmpty ? "—" : psd.folder}',
                    style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          widget.ctrl.selectPsd(psd);
                          widget.ctrl.runStudioAction(
                            action: 'open_psd',
                            label: 'Open ${psd.filename}',
                            params: {'psd': psd.path},
                            isPhotoshopEdit: true,
                          );
                        },
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Open PSD'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final selected = ctrl.selectedPsd;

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
                      title: 'PSD Browser & Mask Control',
                      subtitle: 'JSX bridge selects mask frames only — skips background, flowers, text & decor',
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
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                  itemCount: ctrl.psds.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final psd = ctrl.psds[idx];
                    final isSelected = selected?.id == psd.id;
                    return StudioCard(
                      highlightGold: isSelected,
                      onTap: () => ctrl.selectPsd(psd),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 96,
                            height: 60,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: RemoteThumb(
                                api: ctrl.api,
                                rawUrl: psd.thumbnailUrl,
                                fallbackIcon: Icons.style_outlined,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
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
                                    StatusPill(label: '${psd.frameCount} masks', color: StudioColors.info),
                                  ],
                                ),
                                if (psd.folder.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    psd.folder,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: StudioColors.textSecondary),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Preview PSD',
                            onPressed: () => _showPreview(psd),
                            icon: const Icon(Icons.visibility_outlined, color: StudioColors.gold),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        // Mask & PSD Control Action Bar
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
                FilledButton.icon(
                  onPressed: selected == null || ctrl.isBusy('action_open_psd')
                      ? null
                      : () => ctrl.runStudioAction(
                            action: 'open_psd',
                            label: 'Open PSD',
                            params: {'psd': selected.path},
                            isPhotoshopEdit: true,
                          ),
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Open PSD'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: selected == null ? null : () => _showPreview(selected),
                  icon: const Icon(Icons.preview, size: 18),
                  label: const Text('Preview'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: ctrl.isBusy('action_select_masks')
                      ? null
                      : () => ctrl.runStudioAction(
                            action: 'select_masks',
                            label: 'Select Masks',
                            params: {
                              if (selected != null) 'psd': selected.path,
                              'exclude_non_frame_layers': true,
                            },
                            isPhotoshopEdit: true,
                          ),
                  icon: const Icon(Icons.select_all, size: 18),
                  label: const Text('Select Masks'),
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
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => ctrl.selectedPhotoIds.isNotEmpty
                      ? ctrl.sendSelectedPhotosToPhotoshop()
                      : ctrl.runLegacyCommand('place', 'Place Photos'),
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: const Text('Place Photos'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => ctrl.runLegacyCommand('save', 'Save PSD'),
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save PSD'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
