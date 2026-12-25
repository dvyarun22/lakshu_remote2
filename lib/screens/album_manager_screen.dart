import 'package:flutter/material.dart';

import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

class AlbumManagerScreen extends StatefulWidget {
  const AlbumManagerScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<AlbumManagerScreen> createState() => _AlbumManagerScreenState();
}

class _AlbumManagerScreenState extends State<AlbumManagerScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.ctrl.config.isConfigured && widget.ctrl.projects.isEmpty) {
        widget.ctrl.loadProjects();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final p = ctrl.activeProject;
    final wide = MediaQuery.of(context).size.width >= 600;
    final cols = wide ? 3 : 2;

    return RefreshIndicator(
      color: StudioColors.goldBright,
      onRefresh: () => ctrl.loadProjects(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Row(
            children: [
              const Expanded(
                child: SectionHeader(
                  title: 'Album Manager',
                  subtitle: 'Live metadata from Windows THAANVI Album Studio',
                ),
              ),
              IconButton(
                tooltip: 'Refresh projects',
                onPressed: ctrl.loadingProjects ? null : () => ctrl.loadProjects(),
                icon: ctrl.loadingProjects
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.gold),
                      )
                    : const Icon(Icons.refresh, color: StudioColors.gold),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (ctrl.projectsError.isNotEmpty) ...[
            ErrorBanner(
              message: ctrl.projectsError,
              onRetry: () => ctrl.loadProjects(),
              onOpenSettings: () => ctrl.selectSection(StudioSection.settings),
            ),
            const SizedBox(height: 12),
          ],
          if (ctrl.projects.isNotEmpty) ...[
            StudioCard(
              child: DropdownButtonFormField<String>(
                value: p != null && ctrl.projects.any((item) => item.id == p.id)
                    ? p.id
                    : ctrl.projects.first.id,
                dropdownColor: StudioColors.surfaceElevated,
                decoration: const InputDecoration(labelText: 'Active Project'),
                items: ctrl.projects
                    .map(
                      (item) => DropdownMenuItem(
                        value: item.id,
                        child: Text(item.name, overflow: TextOverflow.ellipsis),
                      ),
                    )
                    .toList(),
                onChanged: (id) {
                  if (id == null) return;
                  final found = ctrl.projects.firstWhere((item) => item.id == id);
                  ctrl.selectProject(found);
                },
              ),
            ),
            const SizedBox(height: 12),
          ],
          StudioCard(
            highlightGold: p != null,
            child: p == null
                ? EmptyStateBox(
                    icon: Icons.photo_album_outlined,
                    title: 'No Project Loaded',
                    message: ctrl.config.isConfigured
                        ? 'Tap Refresh to fetch projects from GET /api/projects.'
                        : 'Configure your PC server in Settings first.',
                    actionLabel: ctrl.config.isConfigured ? 'Load Projects' : 'Open Settings',
                    onAction: () => ctrl.config.isConfigured
                        ? ctrl.loadProjects()
                        : ctrl.selectSection(StudioSection.settings),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(title: 'Current Project Details'),
                      const SizedBox(height: 8),
                      KeyValueRow(label: 'Project Name', value: p.name),
                      KeyValueRow(label: 'Album Size', value: p.albumSize),
                      KeyValueRow(label: 'Event Type', value: p.eventType),
                      KeyValueRow(
                        label: 'Current Sheet',
                        value: p.totalSheets > 0
                            ? '${p.currentSheet} / ${p.totalSheets}'
                            : '${p.currentSheet}',
                      ),
                      KeyValueRow(label: 'Traditional', value: '${p.traditionalCount} photos'),
                      KeyValueRow(label: 'Candid', value: '${p.candidCount} photos'),
                      KeyValueRow(label: 'PSD Template', value: p.psdTemplate),
                      KeyValueRow(label: 'Output Folder', value: p.outputFolder),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Studio Workflow Actions',
            subtitle: 'Executes existing Windows Python Studio functions (no duplicate Android logic)',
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
                label: 'Auto PSD',
                subtitle: 'auto_psd',
                icon: Icons.auto_fix_high,
                gold: true,
                busy: ctrl.isBusy('action_auto_psd'),
                onPressed: () => ctrl.runLegacyCommand('auto_psd', 'Auto PSD'),
              ),
              StudioActionTile(
                label: 'Build All',
                subtitle: 'build_all',
                icon: Icons.grid_view_rounded,
                gold: true,
                busy: ctrl.isBusy('action_build_all'),
                onPressed: () async {
                  final ok = await showStudioConfirmDialog(
                    context,
                    title: 'Build All Sheets?',
                    message: 'Start building all sheets in Photoshop via Windows Album Studio?',
                    confirmLabel: 'Build All',
                  );
                  if (ok) ctrl.runLegacyCommand('build_all', 'Build All');
                },
              ),
              StudioActionTile(
                label: 'One Click Album',
                subtitle: 'one_click',
                icon: Icons.bolt_rounded,
                gold: true,
                busy: ctrl.isBusy('action_one_click'),
                onPressed: () async {
                  final ok = await showStudioConfirmDialog(
                    context,
                    title: 'One-Click Album Build?',
                    message: 'Run the full automated album workflow on the PC?',
                    confirmLabel: 'Start',
                  );
                  if (ok) ctrl.runLegacyCommand('one_click', 'One Click Album');
                },
              ),
              StudioActionTile(
                label: 'Save PSD + JPG',
                subtitle: 'save',
                icon: Icons.save_alt,
                busy: ctrl.isBusy('action_save'),
                onPressed: () => ctrl.runLegacyCommand('save', 'Save PSD + JPG'),
              ),
              StudioActionTile(
                label: 'Previous Sheet',
                subtitle: 'prev_sheet',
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
                subtitle: 'next_sheet',
                icon: Icons.skip_next_rounded,
                busy: ctrl.isBusy('action_next_sheet'),
                onPressed: () => ctrl.runStudioAction(
                  action: 'next_sheet',
                  label: 'Next Sheet',
                  isPhotoshopEdit: true,
                ),
              ),
              StudioActionTile(
                label: 'Undo',
                subtitle: 'undo',
                icon: Icons.undo_rounded,
                busy: ctrl.isBusy('action_undo'),
                onPressed: () => ctrl.runLegacyCommand('undo', 'Undo'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
