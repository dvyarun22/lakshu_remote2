import 'package:flutter/material.dart';

import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';
import 'flipbook_showcase_screen.dart';
import 'manual_ai_album_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  Widget build(BuildContext context) {
    final connected = ctrl.status.connected;
    final project = ctrl.activeProject;
    final wide = MediaQuery.of(context).size.width >= 600;
    final cols = wide ? 3 : 2;

    return RefreshIndicator(
      color: StudioColors.goldBright,
      backgroundColor: StudioColors.surfaceElevated,
      onRefresh: () => ctrl.refreshStatus(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          if (ctrl.availableUpdate != null && ctrl.availableUpdate!.hasUpdate) ...[
            StudioCard(
              highlightGold: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.system_update_rounded, color: StudioColors.goldBright),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'New Update Available: v${ctrl.availableUpdate!.versionName}',
                          style: const TextStyle(
                            color: StudioColors.goldBright,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (ctrl.updateStatus.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      ctrl.updateStatus,
                      style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12),
                    ),
                  ],
                  if (ctrl.downloadingUpdate) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: ctrl.updateProgress > 0 ? ctrl.updateProgress : null,
                      color: StudioColors.goldBright,
                      backgroundColor: StudioColors.surfaceHighest,
                    ),
                  ],
                  if (ctrl.updateError.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      ctrl.updateError,
                      style: const TextStyle(color: StudioColors.danger, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: ctrl.downloadingUpdate ? null : () => ctrl.installAvailableUpdate(),
                      icon: const Icon(Icons.download_rounded),
                      label: Text(ctrl.downloadingUpdate ? 'Downloading...' : 'Update App Now'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Branded connection status card
          StudioCard(
            highlightGold: connected,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [StudioColors.goldBright, StudioColors.goldMuted],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.auto_awesome, color: Color(0xFF141108), size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'THAANVI MOBILE STUDIO PRO',
                            style: TextStyle(
                              color: StudioColors.goldBright,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.9,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            ctrl.config.displayAddress,
                            style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh PC status',
                      onPressed: ctrl.connecting ? null : () => ctrl.refreshStatus(),
                      icon: ctrl.connecting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.gold),
                            )
                          : const Icon(Icons.sync, color: StudioColors.gold),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    StatusPill(
                      label: connected
                          ? (ctrl.status.legacyOnly ? 'Connected (Legacy)' : 'Connected (Pro API)')
                          : 'Offline',
                      color: connected ? StudioColors.success : StudioColors.danger,
                    ),
                    if (connected && !ctrl.status.legacyOnly)
                      StatusPill(
                        label: ctrl.status.photoshopRunning ? 'Photoshop Ready' : 'Photoshop Closed',
                        color: ctrl.status.photoshopRunning ? StudioColors.goldBright : StudioColors.warning,
                        icon: Icons.brush,
                      ),
                    if (ctrl.selectedPhotoIds.isNotEmpty)
                      StatusPill(
                        label: '${ctrl.selectedPhotoIds.length} Photos Selected',
                        color: StudioColors.info,
                        icon: Icons.photo_library_outlined,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: StudioColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: ctrl.statusIsError
                          ? StudioColors.danger.withOpacity(0.45)
                          : (ctrl.statusIsSuccess ? StudioColors.success.withOpacity(0.4) : StudioColors.border),
                    ),
                  ),
                  child: Text(
                    ctrl.statusBanner,
                    style: TextStyle(
                      fontSize: 12,
                      color: ctrl.statusIsError
                          ? StudioColors.danger
                          : (ctrl.statusIsSuccess ? StudioColors.success : StudioColors.textSecondary),
                    ),
                  ),
                ),
                if (!ctrl.config.isConfigured || !connected) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => ctrl.config.isConfigured
                              ? ctrl.refreshStatus()
                              : ctrl.selectSection(StudioSection.settings),
                          icon: Icon(ctrl.config.isConfigured ? Icons.wifi_tethering : Icons.settings),
                          label: Text(ctrl.config.isConfigured ? 'Reconnect PC' : 'Configure PC IP'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Active project quick strip
          if (project != null) ...[
            StudioCard(
              onTap: () => ctrl.selectSection(StudioSection.albumManager),
              child: Row(
                children: [
                  const Icon(Icons.menu_book_rounded, color: StudioColors.gold, size: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.name,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${project.albumSize.isEmpty ? 'Size —' : project.albumSize} • Sheet ${project.currentSheet}${project.totalSheets > 0 ? '/${project.totalSheets}' : ''} • T:${project.traditionalCount} C:${project.candidCount}',
                          style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: StudioColors.textMuted),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Owner-private 3D Album Flipbook Showcase (works offline even when PC is off!)
          StudioCard(
            highlightGold: true,
            onTap: () => FlipbookShowcaseScreen.openFullScreen(context, ctrl),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: StudioColors.goldSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: StudioColors.borderGold),
                  ),
                  child: const Icon(Icons.menu_book_rounded, color: StudioColors.goldBright, size: 25),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'MY 3D ALBUMS • SHOWCASE',
                        style: TextStyle(
                          color: StudioColors.goldBright,
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          letterSpacing: 0.4,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Private 3D Flipbook • Straight 16:24 • Rotate 12:36 Full View',
                        style: TextStyle(color: StudioColors.textSecondary, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: StudioColors.goldBright),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Full-screen Mobile Manual AI Album launcher card
          StudioCard(
            highlightGold: true,
            onTap: () => ManualAiAlbumScreen.openFullScreen(context, ctrl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [StudioColors.goldBright, StudioColors.goldMuted],
                        ),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.auto_awesome_mosaic, color: Color(0xFF141108), size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Mobile Manual AI Album',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: StudioColors.goldBright),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Full-screen workspace • AI Album, AI Album 2 & Candid',
                            style: TextStyle(color: StudioColors.textSecondary, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.open_in_full_rounded, color: StudioColors.goldBright, size: 20),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.auto_awesome_mosaic, size: 15, color: Color(0xFF141108)),
                      label: const Text('AI Album', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF141108))),
                      backgroundColor: StudioColors.gold,
                      onPressed: () => ManualAiAlbumScreen.openFullScreen(
                        context,
                        ctrl,
                        initialMode: ManualAiAlbumMode.aiAlbum,
                      ),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.layers_rounded, size: 15, color: StudioColors.goldBright),
                      label: const Text('AI Album 2 (2A/2B)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      backgroundColor: StudioColors.goldSoft,
                      side: const BorderSide(color: StudioColors.borderGold),
                      onPressed: () => ManualAiAlbumScreen.openFullScreen(
                        context,
                        ctrl,
                        initialMode: ManualAiAlbumMode.aiAlbum2,
                      ),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.camera_alt_rounded, size: 15, color: StudioColors.info),
                      label: const Text('Candid', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      backgroundColor: StudioColors.surfaceElevated,
                      side: BorderSide(color: StudioColors.info.withOpacity(0.5)),
                      onPressed: () => ManualAiAlbumScreen.openFullScreen(
                        context,
                        ctrl,
                        initialMode: ManualAiAlbumMode.candid,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Preserved core workflow buttons (existing Auto PSD, ST/PS, Build All PS intact)
          const SectionHeader(
            title: 'Core Album Actions',
            subtitle: 'Preserved direct PC controls (works with legacy /cmd & Studio Pro /action)',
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
                label: 'Place in PS',
                subtitle: 'ST / PS Action',
                icon: Icons.layers,
                busy: ctrl.isBusy('action_place'),
                onPressed: () => ctrl.runLegacyCommand('place', 'Place in PS'),
              ),
              StudioActionTile(
                label: 'Build All Sheets',
                subtitle: 'Build All PS',
                icon: Icons.grid_view_rounded,
                gold: true,
                busy: ctrl.isBusy('action_build_all'),
                onPressed: () => ctrl.runLegacyCommand('build_all', 'Build All Sheets'),
              ),
              StudioActionTile(
                label: 'Save PSD+JPG',
                subtitle: 'Export sheet',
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
                label: 'One-Click Album',
                subtitle: 'Full build',
                icon: Icons.bolt_rounded,
                gold: true,
                busy: ctrl.isBusy('action_one_click'),
                onPressed: () async {
                  final ok = await showStudioConfirmDialog(
                    context,
                    title: 'Run One-Click Album?',
                    message: 'This will start the full album build workflow on your Windows PC.',
                    confirmLabel: 'Start Build',
                  );
                  if (ok) ctrl.runLegacyCommand('one_click', 'One-Click Album');
                },
              ),
            ],
          ),

          const SizedBox(height: 18),

          // Quick Mic Hero Card
          StudioCard(
            highlightGold: ctrl.listening,
            onTap: () => ctrl.selectSection(StudioSection.voice),
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => ctrl.toggleListening(),
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: ctrl.listening
                            ? [StudioColors.danger, const Color(0xFFB91C1C)]
                            : [StudioColors.goldBright, StudioColors.goldMuted],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (ctrl.listening ? StudioColors.danger : StudioColors.gold).withOpacity(0.35),
                          blurRadius: 16,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Icon(
                      ctrl.listening ? Icons.stop_rounded : Icons.mic_rounded,
                      color: ctrl.listening ? Colors.white : const Color(0xFF12100A),
                      size: 30,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ctrl.listening ? 'Listening... Tap mic to stop' : 'Tamil / Tanglish Voice Control',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ctrl.heardText.isNotEmpty
                            ? '"${ctrl.heardText}"'
                            : 'Say "Hi Lakshu, Photoshop open pannu"',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: StudioColors.textSecondary, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: StudioColors.gold),
              ],
            ),
          ),

          const SizedBox(height: 18),

          const SectionHeader(
            title: 'Studio Modules',
            subtitle: 'Jump to any control center section',
          ),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: cols,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.3,
            children: [
              StudioActionTile(
                label: 'Live PC Screen',
                subtitle: 'Touch & keys',
                icon: Icons.desktop_windows_rounded,
                onPressed: () => ctrl.selectSection(StudioSection.liveScreen),
              ),
              StudioActionTile(
                label: 'Album Manager',
                subtitle: 'Projects & sheets',
                icon: Icons.photo_album_outlined,
                onPressed: () => ctrl.selectSection(StudioSection.albumManager),
              ),
              StudioActionTile(
                label: 'Photo Browser',
                subtitle: 'Search ending #',
                icon: Icons.photo_library_outlined,
                onPressed: () => ctrl.selectSection(StudioSection.photoBrowser),
              ),
              StudioActionTile(
                label: 'PSD Browser',
                subtitle: 'Masks & frames',
                icon: Icons.style_outlined,
                onPressed: () => ctrl.selectSection(StudioSection.psdBrowser),
              ),
              StudioActionTile(
                label: 'Photoshop Ctrl',
                subtitle: 'Layers & ST/PS',
                icon: Icons.tune_rounded,
                onPressed: () => ctrl.selectSection(StudioSection.photoshopControl),
              ),
              StudioActionTile(
                label: 'Job Queue',
                subtitle: 'Progress & stop',
                icon: Icons.playlist_play_rounded,
                onPressed: () => ctrl.selectSection(StudioSection.jobQueue),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
