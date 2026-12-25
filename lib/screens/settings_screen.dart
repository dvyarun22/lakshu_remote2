import 'package:flutter/material.dart';

import '../models/studio_models.dart';
import '../services/studio_controller.dart';
import '../services/update_service.dart';
import '../services/voice_service.dart';
import '../theme/studio_theme.dart';
import '../widgets/common_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.ctrl});

  final StudioController ctrl;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _tailscaleCtrl = TextEditingController();
  final TextEditingController _lanCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _photoFolderCtrl = TextEditingController();
  final TextEditingController _psdFolderCtrl = TextEditingController();

  late ConnectionMode _mode;
  bool _hideToken = true;
  bool _saving = false;
  String _testMsg = '';
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    final c = widget.ctrl.config;
    _tailscaleCtrl.text = c.tailscaleIp;
    _lanCtrl.text = c.lanIp;
    _portCtrl.text = c.port.toString();
    _tokenCtrl.text = c.token;
    _mode = c.preferredMode;
    _photoFolderCtrl.text = widget.ctrl.prefs.lastPhotoFolder;
    _psdFolderCtrl.text = widget.ctrl.prefs.lastPsdFolder;
  }

  @override
  void dispose() {
    _tailscaleCtrl.dispose();
    _lanCtrl.dispose();
    _portCtrl.dispose();
    _tokenCtrl.dispose();
    _photoFolderCtrl.dispose();
    _psdFolderCtrl.dispose();
    super.dispose();
  }

  ConnectionConfig _buildDraft() {
    final parsedPort = int.tryParse(_portCtrl.text.trim()) ?? 8765;
    return ConnectionConfig(
      tailscaleIp: _tailscaleCtrl.text.trim(),
      lanIp: _lanCtrl.text.trim(),
      customHost: widget.ctrl.config.customHost,
      port: parsedPort.clamp(1, 65535),
      token: _tokenCtrl.text.trim(),
      preferredMode: _mode,
    );
  }

  Future<void> _saveConnection() async {
    setState(() => _saving = true);
    try {
      final draft = _buildDraft();
      await widget.ctrl.saveConnection(draft);
      await widget.ctrl.savePreferences(
        widget.ctrl.prefs.copyWith(
          lastPhotoFolder: _photoFolderCtrl.text.trim(),
          lastPsdFolder: _psdFolderCtrl.text.trim(),
        ),
      );
      if (mounted) {
        setState(() {
          _testMsg = 'Connection saved securely (X-Token stored in Android Keystore).';
          _testOk = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _testMsg = 'Save failed: $e';
          _testOk = false;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testConnection() async {
    await _saveConnection();
    final ok = await widget.ctrl.refreshStatus();
    if (!mounted) return;
    setState(() {
      _testOk = ok;
      _testMsg = ok
          ? (widget.ctrl.status.legacyOnly
              ? 'Connected in legacy mode (/ping & /cmd).'
              : 'Connected to THAANVI Studio Pro API!')
          : widget.ctrl.status.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final connected = ctrl.status.connected;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        StudioCard(
          highlightGold: connected,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: SectionHeader(
                      title: 'PC Connection Settings',
                      subtitle: 'Tailscale private network recommended (e.g. http://100.x.x.x:8765)',
                    ),
                  ),
                  StatusPill(
                    label: connected ? 'Online' : 'Offline',
                    color: connected ? StudioColors.success : StudioColors.danger,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Tailscale (Preferred)'),
                    selected: _mode == ConnectionMode.tailscale,
                    selectedColor: StudioColors.gold,
                    labelStyle: TextStyle(
                      color: _mode == ConnectionMode.tailscale ? const Color(0xFF141108) : StudioColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setState(() => _mode = ConnectionMode.tailscale),
                  ),
                  ChoiceChip(
                    label: const Text('LAN IP'),
                    selected: _mode == ConnectionMode.lan,
                    selectedColor: StudioColors.gold,
                    labelStyle: TextStyle(
                      color: _mode == ConnectionMode.lan ? const Color(0xFF141108) : StudioColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => setState(() => _mode = ConnectionMode.lan),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tailscaleCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Tailscale IP (e.g. 100.x.x.x)',
                  prefixIcon: Icon(Icons.vpn_lock, color: StudioColors.gold),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _lanCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'LAN IP (optional, e.g. 192.168.1.x)',
                  prefixIcon: Icon(Icons.lan_outlined, color: StudioColors.textSecondary),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Port',
                  hintText: '8765',
                  prefixIcon: Icon(Icons.settings_input_component, color: StudioColors.textSecondary),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tokenCtrl,
                obscureText: _hideToken,
                decoration: InputDecoration(
                  labelText: 'Authentication PIN / Pairing Token (X-Token)',
                  prefixIcon: const Icon(Icons.lock_outline, color: StudioColors.gold),
                  suffixIcon: IconButton(
                    icon: Icon(_hideToken ? Icons.visibility : Icons.visibility_off),
                    onPressed: () => setState(() => _hideToken = !_hideToken),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Token is sent only in the X-Token HTTP header and stored via Android EncryptedSharedPreferences. Never placed in URL query strings.',
                style: TextStyle(color: StudioColors.textMuted, fontSize: 11),
              ),
              if (_testMsg.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _testOk ? StudioColors.successSoft : StudioColors.dangerSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (_testOk ? StudioColors.success : StudioColors.danger).withOpacity(0.5),
                    ),
                  ),
                  child: Text(
                    _testMsg,
                    style: TextStyle(
                      color: _testOk ? StudioColors.success : StudioColors.danger,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving ? null : _saveConnection,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Save'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving || ctrl.connecting ? null : _testConnection,
                      icon: ctrl.connecting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF141108)),
                            )
                          : const Icon(Icons.wifi_tethering, size: 18),
                      label: const Text('Test'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: ctrl.connecting ? null : () => ctrl.refreshStatus(),
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Reconnect'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Remembered Studio Folders',
                subtitle: 'Saved automatically across app restarts',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _photoFolderCtrl,
                decoration: const InputDecoration(
                  labelText: 'Last Photo Folder',
                  prefixIcon: Icon(Icons.folder_outlined, color: StudioColors.gold),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _psdFolderCtrl,
                decoration: const InputDecoration(
                  labelText: 'Last PSD Folder',
                  prefixIcon: Icon(Icons.style_outlined, color: StudioColors.gold),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        StudioCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(title: 'Voice & Live Screen Defaults'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: VoiceService.localeLabels.containsKey(ctrl.prefs.voiceLocale)
                    ? ctrl.prefs.voiceLocale
                    : 'ta_IN',
                dropdownColor: StudioColors.surfaceElevated,
                decoration: const InputDecoration(labelText: 'Default Speech Language'),
                items: VoiceService.localeLabels.entries
                    .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) ctrl.savePreferences(ctrl.prefs.copyWith(voiceLocale: v));
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                activeColor: StudioColors.goldBright,
                title: const Text('Tamil TTS Voice Replies'),
                value: ctrl.prefs.ttsEnabled,
                onChanged: (v) => ctrl.savePreferences(ctrl.prefs.copyWith(ttsEnabled: v)),
              ),
              const Divider(),
              KeyValueRow(
                label: 'JPEG Quality',
                value: '${ctrl.prefs.screenSettings.quality}%',
              ),
              KeyValueRow(
                label: 'Refresh Interval',
                value: '${ctrl.prefs.screenSettings.intervalMs} ms',
              ),
              KeyValueRow(
                label: 'Image Width',
                value: '${ctrl.prefs.screenSettings.width} px',
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        StudioCard(
          highlightGold: ctrl.availableUpdate?.hasUpdate == true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'App Auto-Update & About',
                subtitle: 'Checks GitHub Releases automatically on startup',
              ),
              const SizedBox(height: 6),
              const KeyValueRow(label: 'App Name', value: 'THAANVI Mobile Studio Pro'),
              const KeyValueRow(label: 'Package ID', value: 'com.lakshu.remote'),
              const KeyValueRow(
                label: 'Installed Ver',
                value: 'v$kAppVersion (build $kAppBuildNumber)',
              ),
              KeyValueRow(
                label: 'API Mode',
                value: ctrl.status.connected
                    ? (ctrl.status.legacyOnly ? 'Legacy (/ping, /cmd)' : 'Studio Pro REST API')
                    : 'Disconnected',
              ),
              if (ctrl.updateStatus.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  ctrl.updateStatus,
                  style: TextStyle(
                    fontSize: 12,
                    color: ctrl.availableUpdate?.hasUpdate == true
                        ? StudioColors.goldBright
                        : StudioColors.textSecondary,
                  ),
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
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: ctrl.checkingUpdate || ctrl.downloadingUpdate
                          ? null
                          : () => ctrl.checkForUpdates(silent: false),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Check Updates'),
                    ),
                  ),
                  if (ctrl.availableUpdate?.hasUpdate == true) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: ctrl.downloadingUpdate ? null : () => ctrl.installAvailableUpdate(),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Update Now'),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
