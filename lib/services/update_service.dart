import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Build identity injected at CI time via `--dart-define`.
const String kAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: '0.3.0');
const int kAppBuildNumber = int.fromEnvironment('APP_BUILD_NUMBER', defaultValue: 0);

const String kGithubReleasesLatestUrl =
    'https://api.github.com/repos/dvyarun22/lakshu_remote2/releases/latest';

class UpdateInfo {
  const UpdateInfo({
    required this.versionName,
    required this.buildNumber,
    required this.apkDownloadUrl,
    required this.releaseNotes,
    required this.hasUpdate,
  });

  final String versionName;
  final int buildNumber;
  final String apkDownloadUrl;
  final String releaseNotes;
  final bool hasUpdate;
}

/// Checks public GitHub Releases for new APK builds, downloads with progress,
/// and invokes Android's native Package Installer via MainActivity MethodChannel.
class UpdateService {
  UpdateService({http.Client? client}) : _http = client ?? http.Client();

  static const MethodChannel _channel = MethodChannel('com.lakshu.remote/updater');
  final http.Client _http;

  Future<UpdateInfo?> checkForUpdate({
    int currentBuild = kAppBuildNumber,
    String currentVersion = kAppVersion,
  }) async {
    final res = await _http
        .get(
          Uri.parse(kGithubReleasesLatestUrl),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 10));

    if (res.statusCode == 404) return null; // No release published yet.
    if (res.statusCode != 200) {
      throw Exception('Update check failed (HTTP ${res.statusCode})');
    }

    final map = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = (map['tag_name'] ?? '').toString();
    final notes = (map['body'] ?? '').toString();
    final assets = (map['assets'] as List?)?.whereType<Map>() ?? const [];

    String apkUrl = '';
    String versionJsonUrl = '';
    for (final raw in assets) {
      final name = (raw['name'] ?? '').toString().toLowerCase();
      final url = (raw['browser_download_url'] ?? '').toString();
      if (name.endsWith('.apk') && url.isNotEmpty) {
        apkUrl = url;
      } else if (name == 'version.json' && url.isNotEmpty) {
        versionJsonUrl = url;
      }
    }
    if (apkUrl.isEmpty) return null;

    int remoteBuild = _parseBuildNumberFromTag(tag);
    String remoteVersion = tag.replaceFirst(RegExp(r'^v'), '');

    if (versionJsonUrl.isNotEmpty) {
      try {
        final vRes = await _http.get(Uri.parse(versionJsonUrl)).timeout(const Duration(seconds: 6));
        if (vRes.statusCode == 200) {
          final vMap = jsonDecode(vRes.body) as Map<String, dynamic>;
          final b = int.tryParse((vMap['build_number'] ?? '').toString());
          if (b != null) remoteBuild = b;
          final vn = (vMap['version_name'] ?? '').toString();
          if (vn.isNotEmpty) remoteVersion = vn;
        }
      } catch (_) {}
    }

    final hasUpdate = remoteBuild > 0
        ? remoteBuild > currentBuild
        : (remoteVersion.isNotEmpty && remoteVersion != currentVersion);

    return UpdateInfo(
      versionName: remoteVersion.isEmpty ? 'latest' : remoteVersion,
      buildNumber: remoteBuild,
      apkDownloadUrl: apkUrl,
      releaseNotes: notes,
      hasUpdate: hasUpdate,
    );
  }

  /// Downloads the release APK into Android cacheDir and launches the installer.
  Future<void> downloadAndInstall(
    UpdateInfo info, {
    required void Function(double progress, String status) onProgress,
  }) async {
    if (!Platform.isAndroid) {
      throw Exception('In-app APK installation is supported on Android only.');
    }

    bool canInstall = false;
    try {
      canInstall = await _channel.invokeMethod<bool>('canRequestInstall') ?? false;
      if (!canInstall) {
        await _channel.invokeMethod('openInstallPermissionSettings');
        throw Exception(
          'Allow "Install unknown apps" for Thaanvi Studio in Android Settings, then tap Update again.',
        );
      }
    } on MissingPluginException {
      throw Exception(
        'This installed APK build is missing the native updater. Download app-release.apk once from https://github.com/dvyarun22/lakshu_remote2/releases/latest and install it.',
      );
    }

    onProgress(0.0, 'Connecting to GitHub Releases...');
    final cacheDir = await _channel.invokeMethod<String>('getCacheDir');
    if (cacheDir == null || cacheDir.isEmpty) {
      throw Exception('Could not access app cache directory.');
    }

    final file = File('$cacheDir/thaanvi_studio_update.apk');
    if (await file.exists()) {
      await file.delete();
    }

    final req = http.Request('GET', Uri.parse(info.apkDownloadUrl));
    final streamed = await _http.send(req).timeout(const Duration(seconds: 60));
    if (streamed.statusCode != 200) {
      throw Exception('Download failed (HTTP ${streamed.statusCode})');
    }

    final total = streamed.contentLength ?? 0;
    int received = 0;
    final sink = file.openWrite();

    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress(
            (received / total).clamp(0.0, 1.0),
            'Downloading ${(received / 1048576).toStringAsFixed(1)} / ${(total / 1048576).toStringAsFixed(1)} MB',
          );
        } else {
          onProgress(0.0, 'Downloading ${(received / 1048576).toStringAsFixed(1)} MB...');
        }
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    onProgress(1.0, 'Opening Android Installer...');
    await _channel.invokeMethod('installApk', {'path': file.path});
  }

  static int _parseBuildNumberFromTag(String tag) {
    final m = RegExp(r'(\d+)$').firstMatch(tag.trim());
    return int.tryParse(m?.group(1) ?? '') ?? 0;
  }

  void dispose() {
    _http.close();
  }
}
