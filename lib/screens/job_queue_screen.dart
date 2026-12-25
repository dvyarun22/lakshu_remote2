import 'package:flutter/material.dart';

import '../models/studio_models.dart';
import '../services/studio_controller.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

class JobQueueScreen extends StatefulWidget {
  const JobQueueScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<JobQueueScreen> createState() => _JobQueueScreenState();
}

class _JobQueueScreenState extends State<JobQueueScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.ctrl.config.isConfigured) {
        widget.ctrl.loadJobs();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final current = ctrl.currentJob;

    return RefreshIndicator(
      color: StudioColors.goldBright,
      onRefresh: () => ctrl.loadJobs(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          Row(
            children: [
              const Expanded(
                child: SectionHeader(
                  title: 'Job Queue',
                  subtitle: 'Single-threaded Photoshop execution (no concurrent edits)',
                ),
              ),
              IconButton(
                tooltip: 'Refresh status',
                onPressed: ctrl.loadingJobs ? null : () => ctrl.loadJobs(),
                icon: ctrl.loadingJobs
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

          // Emergency stop bar
          StudioActionTile(
            label: 'Emergency Stop',
            subtitle: 'Abort current job & clear active automation',
            icon: Icons.stop_circle_outlined,
            danger: true,
            busy: ctrl.isBusy('emergency_stop'),
            onPressed: () async {
              final ok = await showStudioConfirmDialog(
                context,
                title: 'Emergency Stop?',
                message: 'Stop the active Photoshop automation job immediately?',
                confirmLabel: 'Stop Now',
                destructive: true,
              );
              if (ok) ctrl.triggerEmergencyStop();
            },
          ),
          const SizedBox(height: 12),

          if (ctrl.jobsError.isNotEmpty) ...[
            ErrorBanner(
              message: ctrl.jobsError,
              onRetry: () => ctrl.loadJobs(),
              onOpenSettings: () => ctrl.selectSection(StudioSection.settings),
            ),
            const SizedBox(height: 12),
          ],

          // Current job
          const SectionHeader(title: 'Current Job'),
          const SizedBox(height: 8),
          if (current == null)
            const StudioCard(
              child: Text(
                'No active job running on the PC.',
                style: TextStyle(color: StudioColors.textSecondary, fontSize: 13),
              ),
            )
          else
            _JobCard(
              job: current,
              highlight: true,
              onRefresh: current.id.isNotEmpty ? () => ctrl.unawaitedRefreshJob(current.id) : null,
            ),

          const SizedBox(height: 16),
          SectionHeader(title: 'Pending Jobs (${ctrl.pendingJobs.length})'),
          const SizedBox(height: 8),
          if (ctrl.pendingJobs.isEmpty)
            const StudioCard(
              child: Text('No pending jobs.', style: TextStyle(color: StudioColors.textSecondary, fontSize: 13)),
            )
          else
            ...ctrl.pendingJobs.map(
              (job) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _JobCard(
                  job: job,
                  onCancel: () async {
                    final ok = await showStudioConfirmDialog(
                      context,
                      title: 'Cancel Pending Job?',
                      message: 'Cancel "${job.name}" (${job.id})?',
                      confirmLabel: 'Cancel Job',
                      destructive: true,
                    );
                    if (ok) {
                      await ctrl.runStudioAction(
                        action: 'cancel_job',
                        label: 'Cancel Job',
                        params: {'job_id': job.id},
                      );
                      ctrl.loadJobs();
                    }
                  },
                ),
              ),
            ),

          const SizedBox(height: 16),
          SectionHeader(title: 'Failed Jobs (${ctrl.failedJobs.length})'),
          const SizedBox(height: 8),
          if (ctrl.failedJobs.isEmpty)
            const StudioCard(
              child: Text('No failed jobs.', style: TextStyle(color: StudioColors.textSecondary, fontSize: 13)),
            )
          else
            ...ctrl.failedJobs.map(
              (job) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _JobCard(
                  job: job,
                  onRetry: () async {
                    await ctrl.runStudioAction(
                      action: 'retry_job',
                      label: 'Retry Job',
                      params: {'job_id': job.id},
                    );
                    ctrl.loadJobs();
                  },
                ),
              ),
            ),

          const SizedBox(height: 16),
          SectionHeader(title: 'Completed Jobs (${ctrl.completedJobs.length})'),
          const SizedBox(height: 8),
          if (ctrl.completedJobs.isEmpty)
            const StudioCard(
              child: Text('No completed jobs yet.', style: TextStyle(color: StudioColors.textSecondary, fontSize: 13)),
            )
          else
            ...ctrl.completedJobs.map(
              (job) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _JobCard(job: job),
              ),
            ),
        ],
      ),
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    this.highlight = false,
    this.onCancel,
    this.onRetry,
    this.onRefresh,
  });

  final JobItem job;
  final bool highlight;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onRefresh;

  Color get _statusColor {
    if (job.isRunning) return StudioColors.goldBright;
    if (job.isCompleted) return StudioColors.success;
    if (job.isFailed) return StudioColors.danger;
    if (job.isCancelled) return StudioColors.textMuted;
    return StudioColors.info;
  }

  @override
  Widget build(BuildContext context) {
    return StudioCard(
      highlightGold: highlight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  job.name,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              StatusPill(label: job.status.toUpperCase(), color: _statusColor),
            ],
          ),
          if (job.currentSheet.isNotEmpty || job.id.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '${job.id.isNotEmpty ? 'ID: ${job.id}' : ''}${job.currentSheet.isNotEmpty ? '  •  Sheet: ${job.currentSheet}' : ''}',
              style: const TextStyle(color: StudioColors.textSecondary, fontSize: 11.5),
            ),
          ],
          if (job.isRunning || job.progress > 0) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: job.progress > 0 ? (job.progress / 100.0).clamp(0.0, 1.0) : null,
                backgroundColor: StudioColors.surfaceHighest,
                color: _statusColor,
                minHeight: 7,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${job.progress.round()}%',
              style: TextStyle(color: _statusColor, fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ],
          if (job.message.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(job.message, style: const TextStyle(fontSize: 12, color: StudioColors.textSecondary)),
          ],
          if (job.error.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: StudioColors.dangerSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                job.error,
                style: const TextStyle(color: StudioColors.danger, fontSize: 12),
              ),
            ),
          ],
          if (onCancel != null || onRetry != null || onRefresh != null) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (onRefresh != null)
                  TextButton.icon(
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                if (onCancel != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: StudioColors.danger),
                    onPressed: onCancel,
                    icon: const Icon(Icons.cancel_outlined, size: 16),
                    label: const Text('Cancel'),
                  ),
                if (onRetry != null)
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.replay, size: 16),
                    label: const Text('Retry'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
