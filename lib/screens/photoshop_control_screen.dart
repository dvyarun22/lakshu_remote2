import 'package:flutter/material.dart';

import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

class PhotoshopControlScreen extends StatelessWidget {
  const PhotoshopControlScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 600;
    final cols = wide ? 3 : 2;
    final busyPs = ctrl.photoshopEditInFlight;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        StudioCard(
          highlightGold: ctrl.status.photoshopRunning,
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFF001E36),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF31A8FF), width: 1.4),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'Ps',
                  style: TextStyle(
                    color: Color(0xFF31A8FF),
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ctrl.status.photoshopRunning ? 'Adobe Photoshop Active' : 'Photoshop Control Center',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ctrl.status.activeDocument.isNotEmpty
                          ? 'Document: ${ctrl.status.activeDocument}'
                          : 'Single-operation safety enabled (no concurrent edits)',
                      style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (busyPs)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: StudioColors.gold),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const SectionHeader(
          title: 'Photoshop & ST / PS Actions',
          subtitle: 'Runs via Windows JSX bridge and existing Studio endpoints',
        ),
        const SizedBox(height: 10),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: cols,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 2.15,
          children: [
            StudioActionTile(
              label: 'Open Photoshop',
              subtitle: 'Launch / focus',
              icon: Icons.open_in_new_rounded,
              gold: true,
              busy: ctrl.isBusy('action_open_photoshop'),
              onPressed: () => ctrl.runStudioAction(
                action: 'open_photoshop',
                label: 'Open Photoshop',
              ),
            ),
            StudioActionTile(
              label: 'Show Layers',
              subtitle: 'F7 panel',
              icon: Icons.layers_outlined,
              busy: ctrl.isBusy('action_show_layers'),
              onPressed: () => ctrl.runStudioAction(
                action: 'show_layers',
                label: 'Show Layers Panel',
              ),
            ),
            StudioActionTile(
              label: 'Select Masks',
              subtitle: 'Photo frames only',
              icon: Icons.select_all_rounded,
              gold: true,
              busy: ctrl.isBusy('action_select_masks'),
              onPressed: () => ctrl.runStudioAction(
                action: 'select_masks',
                label: 'Select Mask Frames',
                params: {'exclude_non_frame_layers': true},
                isPhotoshopEdit: true,
              ),
            ),
            StudioActionTile(
              label: 'Place in PS',
              subtitle: ctrl.selectedPhotoIds.isNotEmpty
                  ? '${ctrl.selectedPhotoIds.length} selected'
                  : 'ST / PS action',
              icon: Icons.add_photo_alternate_outlined,
              busy: ctrl.isBusy('action_place') || ctrl.isBusy('action_place_photos'),
              onPressed: () => ctrl.selectedPhotoIds.isNotEmpty
                  ? ctrl.sendSelectedPhotosToPhotoshop()
                  : ctrl.runLegacyCommand('place', 'Place in PS'),
            ),
            StudioActionTile(
              label: 'Auto PSD',
              subtitle: 'auto_psd',
              icon: Icons.auto_fix_high,
              busy: ctrl.isBusy('action_auto_psd'),
              onPressed: () => ctrl.runLegacyCommand('auto_psd', 'Auto PSD'),
            ),
            StudioActionTile(
              label: 'Build All PS',
              subtitle: 'build_all',
              icon: Icons.grid_view_rounded,
              busy: ctrl.isBusy('action_build_all'),
              onPressed: () => ctrl.runLegacyCommand('build_all', 'Build All PS'),
            ),
            StudioActionTile(
              label: 'Save PSD',
              subtitle: 'Ctrl+S',
              icon: Icons.save_outlined,
              busy: ctrl.isBusy('action_save_psd'),
              onPressed: () => ctrl.runStudioAction(
                action: 'save_psd',
                label: 'Save PSD',
                allowLegacyFallback: true,
                legacyCommand: 'save',
                isPhotoshopEdit: true,
              ),
            ),
            StudioActionTile(
              label: 'Export JPG',
              subtitle: 'High quality JPG',
              icon: Icons.image_outlined,
              busy: ctrl.isBusy('action_export_jpg'),
              onPressed: () => ctrl.runStudioAction(
                action: 'export_jpg',
                label: 'Export JPG',
                isPhotoshopEdit: true,
              ),
            ),
            StudioActionTile(
              label: 'Save PSD+JPG',
              subtitle: 'Legacy save',
              icon: Icons.save_alt,
              busy: ctrl.isBusy('action_save'),
              onPressed: () => ctrl.runLegacyCommand('save', 'Save PSD+JPG'),
            ),
            StudioActionTile(
              label: 'Undo',
              subtitle: 'Ctrl+Z',
              icon: Icons.undo_rounded,
              busy: ctrl.isBusy('action_undo'),
              onPressed: () => ctrl.runLegacyCommand('undo', 'Undo'),
            ),
            StudioActionTile(
              label: 'Prev Sheet',
              subtitle: 'Navigate back',
              icon: Icons.skip_previous_rounded,
              busy: ctrl.isBusy('action_prev_sheet'),
              onPressed: () => ctrl.runStudioAction(
                action: 'prev_sheet',
                label: 'Previous Sheet',
                isPhotoshopEdit: true,
              ),
            ),
            StudioActionTile(
              label: 'Next Sheet',
              subtitle: 'Navigate forward',
              icon: Icons.skip_next_rounded,
              busy: ctrl.isBusy('action_next_sheet'),
              onPressed: () => ctrl.runStudioAction(
                action: 'next_sheet',
                label: 'Next Sheet',
                isPhotoshopEdit: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        StudioActionTile(
          label: 'Emergency Stop Automation',
          subtitle: 'Immediately halts running Photoshop / Python automation',
          icon: Icons.stop_circle_outlined,
          danger: true,
          busy: ctrl.isBusy('emergency_stop'),
          onPressed: () async {
            final ok = await showStudioConfirmDialog(
              context,
              title: 'Emergency Stop?',
              message: 'This sends POST /emergency-stop to immediately halt PC automation.',
              confirmLabel: 'STOP NOW',
              destructive: true,
            );
            if (ok) ctrl.triggerEmergencyStop();
          },
        ),
      ],
    );
  }
}
