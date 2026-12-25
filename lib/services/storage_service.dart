import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/studio_models.dart';

/// Persists connection settings and UI preferences.
/// Authentication tokens are stored exclusively via FlutterSecureStorage
/// (Android Keystore EncryptedSharedPreferences). Legacy plaintext `token`
/// values from SharedPreferences are automatically migrated and deleted.
class StorageService {
  StorageService({
    FlutterSecureStorage? secureStorage,
  }) : _secure = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _secure;

  static const _kTokenSecure = 'thaanvi_x_token';
  static const _kLegacyHost = 'host';
  static const _kLegacyToken = 'token';

  static const _kTailscaleIp = 'cfg_tailscale_ip';
  static const _kLanIp = 'cfg_lan_ip';
  static const _kCustomHost = 'cfg_custom_host';
  static const _kPort = 'cfg_port';
  static const _kMode = 'cfg_mode';

  static const _kVoiceLocale = 'pref_voice_locale';
  static const _kTtsEnabled = 'pref_tts_enabled';
  static const _kVoiceManualStop = 'pref_voice_manual_stop';
  static const _kVoiceTargetMode = 'pref_voice_target_mode';
  static const _kCompactCards = 'pref_compact_cards';
  static const _kLastProjectId = 'pref_last_project_id';
  static const _kLastPhotoFolder = 'pref_last_photo_folder';
  static const _kLastPsdFolder = 'pref_last_psd_folder';
  static const _kScreenQuality = 'pref_screen_quality';
  static const _kScreenInterval = 'pref_screen_interval_ms';
  static const _kScreenWidth = 'pref_screen_width';

  Future<ConnectionConfig> loadConnectionConfig() async {
    final prefs = await SharedPreferences.getInstance();
    var tailscaleIp = prefs.getString(_kTailscaleIp) ?? '';
    var lanIp = prefs.getString(_kLanIp) ?? '';
    var customHost = prefs.getString(_kCustomHost) ?? '';
    var port = prefs.getInt(_kPort) ?? 8765;
    final modeRaw = prefs.getString(_kMode) ?? ConnectionMode.tailscale.name;

    // Migrate legacy single `host` field without breaking existing user setup.
    if (tailscaleIp.isEmpty && lanIp.isEmpty && customHost.isEmpty) {
      final legacyHost = (prefs.getString(_kLegacyHost) ?? '').trim();
      if (legacyHost.isNotEmpty) {
        final parsed = _parseLegacyHost(legacyHost);
        port = parsed.port ?? 8765;
        if (parsed.host.startsWith('100.')) {
          tailscaleIp = parsed.host;
        } else if (parsed.host.startsWith('192.168.') ||
            parsed.host.startsWith('10.') ||
            parsed.host.startsWith('172.')) {
          lanIp = parsed.host;
        } else {
          customHost = legacyHost;
        }
      }
    }

    String token = '';
    try {
      token = (await _secure.read(key: _kTokenSecure)) ?? '';
    } catch (_) {
      token = '';
    }

    // One-time migration from legacy SharedPreferences token into secure storage.
    final legacyToken = (prefs.getString(_kLegacyToken) ?? '').trim();
    if (token.isEmpty && legacyToken.isNotEmpty) {
      token = legacyToken;
      try {
        await _secure.write(key: _kTokenSecure, value: legacyToken);
        await prefs.remove(_kLegacyToken);
      } catch (_) {
        // Keep in-memory token; don't silently lose user pairing on keystore issues.
      }
    }

    final mode = ConnectionMode.values.firstWhere(
      (m) => m.name == modeRaw,
      orElse: () => ConnectionMode.tailscale,
    );

    return ConnectionConfig(
      tailscaleIp: tailscaleIp,
      lanIp: lanIp,
      customHost: customHost,
      port: port,
      token: token,
      preferredMode: mode,
    );
  }

  Future<void> saveConnectionConfig(ConnectionConfig cfg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTailscaleIp, cfg.tailscaleIp.trim());
    await prefs.setString(_kLanIp, cfg.lanIp.trim());
    await prefs.setString(_kCustomHost, cfg.customHost.trim());
    await prefs.setInt(_kPort, cfg.port);
    await prefs.setString(_kMode, cfg.preferredMode.name);
    // Keep legacy host in sync for easy downgrades/debugging.
    if (cfg.activeBaseUrl.isNotEmpty) {
      await prefs.setString(_kLegacyHost, cfg.activeBaseUrl);
    }

    try {
      if (cfg.token.trim().isEmpty) {
        await _secure.delete(key: _kTokenSecure);
      } else {
        await _secure.write(key: _kTokenSecure, value: cfg.token.trim());
      }
      await prefs.remove(_kLegacyToken);
    } catch (e) {
      throw Exception('Secure token storage error: $e');
    }
  }

  Future<UiPreferences> loadUiPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    return UiPreferences(
      voiceLocale: prefs.getString(_kVoiceLocale) ?? 'ta_IN',
      ttsEnabled: prefs.getBool(_kTtsEnabled) ?? true,
      voiceManualStop: prefs.getBool(_kVoiceManualStop) ?? true,
      voiceTargetMode: prefs.getString(_kVoiceTargetMode) ?? 'auto',
      compactCards: prefs.getBool(_kCompactCards) ?? false,
      lastProjectId: prefs.getString(_kLastProjectId) ?? '',
      lastPhotoFolder: prefs.getString(_kLastPhotoFolder) ?? '',
      lastPsdFolder: prefs.getString(_kLastPsdFolder) ?? '',
      screenSettings: LiveScreenSettings(
        quality: prefs.getInt(_kScreenQuality) ?? 65,
        intervalMs: prefs.getInt(_kScreenInterval) ?? 600,
        width: prefs.getInt(_kScreenWidth) ?? 1280,
      ),
    );
  }

  Future<void> saveUiPreferences(UiPreferences p) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kVoiceLocale, p.voiceLocale);
    await prefs.setBool(_kTtsEnabled, p.ttsEnabled);
    await prefs.setBool(_kVoiceManualStop, p.voiceManualStop);
    await prefs.setString(_kVoiceTargetMode, p.voiceTargetMode);
    await prefs.setBool(_kCompactCards, p.compactCards);
    await prefs.setString(_kLastProjectId, p.lastProjectId);
    await prefs.setString(_kLastPhotoFolder, p.lastPhotoFolder);
    await prefs.setString(_kLastPsdFolder, p.lastPsdFolder);
    await prefs.setInt(_kScreenQuality, p.screenSettings.quality);
    await prefs.setInt(_kScreenInterval, p.screenSettings.intervalMs);
    await prefs.setInt(_kScreenWidth, p.screenSettings.width);
  }

  static const _kHiddenUsedPhotos = 'pref_hidden_used_photos';

  Future<Set<String>> loadHiddenPhotoPaths() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kHiddenUsedPhotos) ?? const [];
    return list.map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toSet();
  }

  Future<void> saveHiddenPhotoPaths(Set<String> paths) async {
    final prefs = await SharedPreferences.getInstance();
    final cleaned = paths.map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toList();
    await prefs.setStringList(_kHiddenUsedPhotos, cleaned);
  }

  _ParsedHost _parseLegacyHost(String raw) {
    var normalized = raw.trim();
    if (!normalized.startsWith('http://') && !normalized.startsWith('https://')) {
      normalized = 'http://$normalized';
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null) return _ParsedHost(host: raw.trim(), port: null);
    return _ParsedHost(
      host: uri.host.isNotEmpty ? uri.host : raw.trim(),
      port: uri.hasPort ? uri.port : null,
    );
  }
}

class _ParsedHost {
  _ParsedHost({required this.host, required this.port});
  final String host;
  final int? port;
}
