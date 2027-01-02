import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/flipbook_models.dart';
import '../models/studio_models.dart';

const String kFlipbookRepoOwner = 'dvyarun22';
const String kFlipbookRepoName = 'lakshu_remote2';
const String kFlipbookRawBase =
    'https://raw.githubusercontent.com/$kFlipbookRepoOwner/$kFlipbookRepoName/main';
const String kFlipbookApiBase =
    'https://api.github.com/repos/$kFlipbookRepoOwner/$kFlipbookRepoName/contents';

/// Loads owner-private 3D Flipbook projects from:
///   1. Offline saved storage on the phone (zero internet / PC needed at client studios!)
///   2. GitHub Cloud (`albums/projects.json` + automatic `albums/` folder scan)
///   3. Connected PC Server (`GET /api/flipbooks` with `X-Token` auth when online)
///
/// Zero extra native plugins: reuses `com.lakshu.remote/updater` MethodChannel
/// (`getFilesDir` with graceful fallback to `getCacheDir`).
class FlipbookService {
  FlipbookService({http.Client? client, String? storageRootOverride})
      : _http = client ?? http.Client(),
        _storageRootOverride = storageRootOverride;

  static const MethodChannel _channel = MethodChannel('com.lakshu.remote/updater');
  final http.Client _http;
  final String? _storageRootOverride;

  String? _resolvedRoot;

  Future<String?> _getStorageRoot() async {
    if (_storageRootOverride != null && _storageRootOverride!.isNotEmpty) {
      return _storageRootOverride;
    }
    if (_resolvedRoot != null && _resolvedRoot!.isNotEmpty) {
      return _resolvedRoot;
    }
    try {
      final filesDir = await _channel.invokeMethod<String>('getFilesDir');
      if (filesDir != null && filesDir.isNotEmpty) {
        _resolvedRoot = '$filesDir/flipbooks';
        return _resolvedRoot;
      }
    } catch (_) {
      // Older APKs may only expose getCacheDir.
    }
    try {
      final cacheDir = await _channel.invokeMethod<String>('getCacheDir');
      if (cacheDir != null && cacheDir.isNotEmpty) {
        _resolvedRoot = '$cacheDir/flipbooks';
        return _resolvedRoot;
      }
    } catch (_) {}
    return null;
  }

  /// Loads all offline-saved flipbooks stored inside the app's private directory.
  Future<List<FlipbookProject>> loadOfflineProjects() async {
    final root = await _getStorageRoot();
    if (root == null) return const [];
    final indexFile = File('$root/index.json');
    if (!await indexFile.exists()) return const [];
    try {
      final raw = await indexFile.readAsString();
      final decoded = jsonDecode(raw);
      final list = decoded is List
          ? decoded
          : (decoded is Map && decoded['projects'] is List ? decoded['projects'] as List : const []);
      return list
          .whereType<Map>()
          .map((m) => FlipbookProject.fromJson(Map<String, dynamic>.from(m)))
          .where((p) => p.slug.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveOfflineIndex(List<FlipbookProject> projects) async {
    final root = await _getStorageRoot();
    if (root == null) return;
    final dir = Directory(root);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('$root/index.json');
    await file.writeAsString(
      jsonEncode({
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'projects': projects.map((p) => p.toJson()).toList(),
      }),
    );
  }

  /// Merges Offline + Cloud + PC Server projects without duplicate slugs.
  Future<List<FlipbookProject>> loadAllProjects({
    ConnectionConfig? pcConfig,
    bool includeCloud = true,
    bool includePc = true,
  }) async {
    final merged = <String, FlipbookProject>{};

    // 1. Offline first (instant, always works even without internet or PC!)
    for (final off in await loadOfflineProjects()) {
      merged[off.slug] = off;
    }

    // 2. GitHub Cloud albums (works 24/7 even when PC is OFF)
    if (includeCloud) {
      final cloudList = await fetchCloudProjects();
      for (final cp in cloudList) {
        final existing = merged[cp.slug];
        if (existing != null && existing.offlineSaved) {
          merged[cp.slug] = existing.copyWith(
            title: cp.title.isNotEmpty ? cp.title : existing.title,
            active: cp.active,
            coverFrontUrl: cp.coverFrontUrl.isNotEmpty ? cp.coverFrontUrl : existing.coverFrontUrl,
            coverBackUrl: cp.coverBackUrl.isNotEmpty ? cp.coverBackUrl : existing.coverBackUrl,
            updatedAt: cp.updatedAt.isNotEmpty ? cp.updatedAt : existing.updatedAt,
          );
        } else {
          merged[cp.slug] = cp;
        }
      }
    }

    // 3. Connected local PC server (/api/flipbooks)
    if (includePc && pcConfig != null && pcConfig.isConfigured && pcConfig.token.isNotEmpty) {
      final pcList = await fetchPcProjects(pcConfig);
      for (final pp in pcList) {
        if (!merged.containsKey(pp.slug)) {
          merged[pp.slug] = pp;
        }
      }
    }

    final result = merged.values.toList();
    result.sort((a, b) {
      // Offline ready projects first, then newest updatedAt / alphabetical.
      if (a.isOfflineReady != b.isOfflineReady) return a.isOfflineReady ? -1 : 1;
      final dateCmp = b.updatedAt.compareTo(a.updatedAt);
      if (dateCmp != 0) return dateCmp;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return result;
  }

  /// Fetches cloud flipbook projects from `albums/projects.json` AND scans `albums/` folders.
  Future<List<FlipbookProject>> fetchCloudProjects() async {
    final bySlug = <String, FlipbookProject>{};

    // Attempt 1: Central multi-project registry (PR #11 schema).
    try {
      final res = await _http
          .get(Uri.parse('$kFlipbookRawBase/albums/projects.json?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final parsed = parseProjectsRegistryJson(res.body);
        for (final p in parsed) {
          bySlug[p.slug] = p;
        }
      }
    } catch (_) {}

    // Attempt 2: Discover any folder under `albums/` via GitHub Contents API
    // (ensures legacy `albums/puberty/` and newly pushed folders appear automatically!).
    try {
      final res = await _http
          .get(
            Uri.parse('$kFlipbookApiBase/albums'),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body);
        if (list is List) {
          for (final raw in list.whereType<Map>()) {
            if (raw['type'] != 'dir') continue;
            final slug = (raw['name'] ?? '').toString().trim();
            if (slug.isEmpty || slug.startsWith('.') || bySlug.containsKey(slug)) continue;
            bySlug[slug] = FlipbookProject(
              slug: slug,
              title: _humanizeSlug(slug),
              source: FlipbookSource.cloud,
              coverFrontUrl: '$kFlipbookRawBase/albums/$slug/sheets/cover_front.jpg',
              coverBackUrl: '$kFlipbookRawBase/albums/$slug/sheets/cover_back.jpg',
              active: true,
              manifestLoaded: false,
            );
          }
        }
      }
    } catch (_) {}

    return bySlug.values.toList();
  }

  /// Fetches projects exposed by the PC server's `GET /api/flipbooks` (PR #11).
  Future<List<FlipbookProject>> fetchPcProjects(ConnectionConfig config) async {
    try {
      final base = config.activeBaseUrl;
      if (base.isEmpty) return const [];
      final res = await _http
          .get(
            Uri.parse('$base/api/flipbooks'),
            headers: {'X-Token': config.token},
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return const [];
      final data = jsonDecode(res.body);
      final rawItems = data is List
          ? data
          : (data is Map && data['projects'] is List
              ? data['projects'] as List
              : (data is Map && data['projects'] is Map
                  ? (data['projects'] as Map).values.toList()
                  : const []));
      final out = <FlipbookProject>[];
      for (final raw in rawItems.whereType<Map>()) {
        final m = Map<String, dynamic>.from(raw);
        final slug = (m['slug'] ?? m['project_id'] ?? '').toString().trim();
        if (slug.isEmpty) continue;
        final sheetCount = m['sheet_count'] is int
            ? m['sheet_count'] as int
            : (int.tryParse('${m['sheet_count'] ?? 0}') ?? 0);
        final hasCover = m['has_cover'] == true;
        out.add(FlipbookProject(
          slug: slug,
          title: (m['title'] ?? _humanizeSlug(slug)).toString(),
          studio: (m['studio'] ?? 'Lakshu Trendz Cinematography').toString(),
          source: FlipbookSource.pc,
          sheetCount: sheetCount,
          hasCover: hasCover,
          coverFrontUrl: hasCover ? '$base/flipbook/$slug/sheets/cover_front.jpg' : '$base/flipbook/$slug/sheets/001.jpg',
          coverBackUrl: hasCover ? '$base/flipbook/$slug/sheets/cover_back.jpg' : '',
          active: m['active'] != false,
          updatedAt: (m['created_at'] ?? m['updated_at'] ?? '').toString(),
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Ensures a project's full sheet list (and covers) is loaded before opening the 3D viewer.
  Future<FlipbookProject> loadProjectManifest(
    FlipbookProject project, {
    ConnectionConfig? pcConfig,
  }) async {
    // Offline saved project already carries local paths and sheets.
    if (project.isOfflineReady && project.sheets.isNotEmpty) {
      return project;
    }

    // Load from PC server if source is PC.
    if (project.source == FlipbookSource.pc && pcConfig != null && pcConfig.isConfigured) {
      final base = pcConfig.activeBaseUrl;
      try {
        final htmlRes = await _http
            .get(Uri.parse('$base/flipbook/${project.slug}/'))
            .timeout(const Duration(seconds: 6));
        if (htmlRes.statusCode == 200) {
          final parsed = parseFlipbookHtmlManifest(
            htmlRes.body,
            slug: project.slug,
            sheetsBaseUrl: '$base/flipbook/${project.slug}/sheets',
            source: FlipbookSource.pc,
            active: project.active,
            updatedAt: project.updatedAt,
          );
          if (parsed != null) return parsed;
        }
      } catch (_) {}
      if (project.sheetCount > 0) {
        final generated = List<FlipbookSheet>.generate(
          project.sheetCount,
          (i) {
            final numStr = (i + 1).toString().padLeft(3, '0');
            return FlipbookSheet(
              index: i + 1,
              label: 'Sheet $numStr',
              file: '$numStr.jpg',
              remoteUrl: '$base/flipbook/${project.slug}/sheets/$numStr.jpg',
            );
          },
        );
        return project.copyWith(sheets: generated, manifestLoaded: true);
      }
      return project;
    }

    // Load from GitHub Cloud `albums/<slug>/index.html` CFG JSON.
    final sheetsBase = '$kFlipbookRawBase/albums/${project.slug}/sheets';
    try {
      final res = await _http
          .get(Uri.parse('$kFlipbookRawBase/albums/${project.slug}/index.html?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final parsed = parseFlipbookHtmlManifest(
          res.body,
          slug: project.slug,
          sheetsBaseUrl: sheetsBase,
          source: FlipbookSource.cloud,
          active: project.active,
          updatedAt: project.updatedAt,
        );
        if (parsed != null && parsed.sheets.isNotEmpty) {
          return parsed;
        }
      }
    } catch (_) {}

    // Fallback: list `albums/<slug>/sheets` directly via GitHub Contents API.
    try {
      final res = await _http
          .get(
            Uri.parse('$kFlipbookApiBase/albums/${project.slug}/sheets'),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body);
        if (list is List) {
          final files = list
              .whereType<Map>()
              .map((m) => (m['name'] ?? '').toString())
              .where((n) => RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(n))
              .toList()
            ..sort();
          final hasFront = files.contains('cover_front.jpg');
          final hasBack = files.contains('cover_back.jpg');
          final sheetFiles = files
              .where((f) => f != 'cover_front.jpg' && f != 'cover_back.jpg')
              .toList();
          final sheets = <FlipbookSheet>[];
          for (var i = 0; i < sheetFiles.length; i++) {
            final f = sheetFiles[i];
            sheets.add(FlipbookSheet(
              index: i + 1,
              label: 'Sheet ${(i + 1).toString().padLeft(3, '0')}',
              file: f,
              remoteUrl: '$sheetsBase/$f',
            ));
          }
          return project.copyWith(
            sheets: sheets,
            sheetCount: sheets.length,
            hasCover: hasFront || hasBack,
            coverFrontUrl: hasFront ? '$sheetsBase/cover_front.jpg' : (sheets.isNotEmpty ? sheets.first.remoteUrl : ''),
            coverBackUrl: hasBack ? '$sheetsBase/cover_back.jpg' : '',
            manifestLoaded: true,
          );
        }
      }
    } catch (_) {}

    return project;
  }

  /// Downloads an entire project (covers + all sheets) into private phone storage
  /// so the owner can showcase it in 3D at ANY studio without internet or PC!
  Future<FlipbookProject> downloadProjectOffline(
    FlipbookProject project, {
    ConnectionConfig? pcConfig,
    void Function(double progress, String status)? onProgress,
  }) async {
    final root = await _getStorageRoot();
    if (root == null) {
      throw Exception('Private app storage is unavailable. Install the latest APK update first.');
    }

    onProgress?.call(0.0, 'Loading sheet list...');
    final full = project.sheets.isNotEmpty
        ? project
        : await loadProjectManifest(project, pcConfig: pcConfig);
    if (full.sheets.isEmpty) {
      throw Exception('No sheets found in "${full.title}".');
    }

    final projDir = Directory('$root/${full.slug}');
    if (!await projDir.exists()) await projDir.create(recursive: true);

    final totalSteps = full.sheets.length + (full.hasCover ? 2 : 0);
    var done = 0;

    String frontLocal = full.coverFrontLocal;
    String backLocal = full.coverBackLocal;

    if (full.hasCover && full.coverFrontUrl.isNotEmpty) {
      onProgress?.call(done / totalSteps, 'Saving front cover...');
      frontLocal = await _downloadFileTo(full.coverFrontUrl, '${projDir.path}/cover_front.jpg');
      done++;
    }
    if (full.hasCover && full.coverBackUrl.isNotEmpty) {
      onProgress?.call(done / totalSteps, 'Saving back cover...');
      backLocal = await _downloadFileTo(full.coverBackUrl, '${projDir.path}/cover_back.jpg');
      done++;
    }

    final savedSheets = <FlipbookSheet>[];
    for (var i = 0; i < full.sheets.length; i++) {
      final sh = full.sheets[i];
      onProgress?.call(
        done / totalSteps,
        'Saving sheet ${i + 1} / ${full.sheets.length}...',
      );
      String localPath = sh.localPath;
      if (sh.remoteUrl.isNotEmpty) {
        localPath = await _downloadFileTo(sh.remoteUrl, '${projDir.path}/${sh.file}');
      }
      savedSheets.add(sh.copyWith(localPath: localPath));
      done++;
    }

    final savedProject = full.copyWith(
      source: FlipbookSource.offline,
      coverFrontLocal: frontLocal,
      coverBackLocal: backLocal,
      sheets: savedSheets,
      sheetCount: savedSheets.length,
      offlineSaved: true,
      cachedSheetCount: savedSheets.where((s) => s.localPath.isNotEmpty).length,
      localDir: projDir.path,
      manifestLoaded: true,
      updatedAt: full.updatedAt.isNotEmpty ? full.updatedAt : DateTime.now().toUtc().toIso8601String(),
    );

    final existing = await loadOfflineProjects();
    final updated = existing.where((p) => p.slug != savedProject.slug).toList()..add(savedProject);
    await _saveOfflineIndex(updated);
    onProgress?.call(1.0, 'Offline Ready (${savedProject.cachedSheetCount} sheets)');
    return savedProject;
  }

  Future<String> _downloadFileTo(String url, String destPath) async {
    final dest = File(destPath);
    if (await dest.exists() && await dest.length() > 1024) {
      return dest.path;
    }
    final res = await _http.get(Uri.parse(url)).timeout(const Duration(seconds: 25));
    if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
      throw Exception('Failed to download $url (HTTP ${res.statusCode})');
    }
    await dest.writeAsBytes(res.bodyBytes, flush: true);
    return dest.path;
  }

  Future<void> removeOfflineProject(String slug) async {
    final root = await _getStorageRoot();
    if (root == null) return;
    final dir = Directory('$root/$slug');
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    final existing = await loadOfflineProjects();
    final updated = existing.where((p) => p.slug != slug).toList();
    await _saveOfflineIndex(updated);
  }

  /// Parses `albums/projects.json` multi-project registry (including stopped projects for owner view!).
  static List<FlipbookProject> parseProjectsRegistryJson(String jsonBody) {
    final decoded = jsonDecode(jsonBody);
    final rawProjects = decoded is Map ? decoded['projects'] : null;
    if (rawProjects is! Map) return const [];
    final out = <FlipbookProject>[];
    rawProjects.forEach((key, value) {
      if (value is! Map) return;
      final m = Map<String, dynamic>.from(value);
      final slug = (m['slug'] ?? m['project_id'] ?? key).toString().trim();
      if (slug.isEmpty) return;
      final hasCover = m['has_cover'] == true;
      final sheetCount = m['sheet_count'] is int
          ? m['sheet_count'] as int
          : (int.tryParse('${m['sheet_count'] ?? 0}') ?? 0);
      final sheetsBase = '$kFlipbookRawBase/albums/$slug/sheets';
      out.add(FlipbookProject(
        slug: slug,
        title: (m['title'] ?? _humanizeSlug(slug)).toString(),
        studio: (m['studio'] ?? 'Lakshu Trendz Cinematography').toString(),
        source: FlipbookSource.cloud,
        sheetCount: sheetCount,
        hasCover: hasCover,
        coverFrontUrl: hasCover ? '$sheetsBase/cover_front.jpg' : '$sheetsBase/001.jpg',
        coverBackUrl: hasCover ? '$sheetsBase/cover_back.jpg' : '',
        active: m['active'] != false,
        updatedAt: (m['created_at'] ?? m['updated_at'] ?? '').toString(),
        manifestLoaded: false,
      ));
    });
    return out;
  }

  /// Extracts `const CFG = {...};` from a published `albums/<slug>/index.html`.
  static FlipbookProject? parseFlipbookHtmlManifest(
    String html, {
    required String slug,
    required String sheetsBaseUrl,
    FlipbookSource source = FlipbookSource.cloud,
    bool active = true,
    String updatedAt = '',
  }) {
    final match = RegExp(r'const\s+CFG\s*=\s*(\{[\s\S]*?\})\s*;').firstMatch(html);
    if (match == null) return null;
    try {
      final cfg = jsonDecode(match.group(1)!) as Map<String, dynamic>;
      final coverMap = cfg['cover'] is Map ? Map<String, dynamic>.from(cfg['cover'] as Map) : const <String, dynamic>{};
      final hasCover = coverMap['has_cover'] == true;
      final frontFile = (coverMap['front'] ?? 'cover_front.jpg').toString();
      final backFile = (coverMap['back'] ?? 'cover_back.jpg').toString();
      final frontHash = (coverMap['front_hash'] ?? '').toString();
      final backHash = (coverMap['back_hash'] ?? '').toString();

      final rawSheets = cfg['sheets'] is List ? cfg['sheets'] as List : const [];
      final sheets = <FlipbookSheet>[];
      for (var i = 0; i < rawSheets.length; i++) {
        final raw = rawSheets[i];
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final file = (m['file'] ?? '').toString();
        if (file.isEmpty) continue;
        final h = (m['hash'] ?? '').toString();
        final idx = m['index'] is int ? m['index'] as int : (i + 1);
        final q = h.isNotEmpty ? '?v=${Uri.encodeQueryComponent(h)}' : '';
        sheets.add(FlipbookSheet(
          index: idx,
          label: (m['label'] ?? 'Sheet ${idx.toString().padLeft(3, '0')}').toString(),
          file: file,
          hash: h,
          remoteUrl: '$sheetsBaseUrl/$file$q',
        ));
      }

      String frontUrl = '';
      String backUrl = '';
      if (hasCover) {
        frontUrl = '$sheetsBaseUrl/$frontFile${frontHash.isNotEmpty ? "?v=${Uri.encodeQueryComponent(frontHash)}" : ""}';
        backUrl = '$sheetsBaseUrl/$backFile${backHash.isNotEmpty ? "?v=${Uri.encodeQueryComponent(backHash)}" : ""}';
      } else if (sheets.isNotEmpty) {
        frontUrl = sheets.first.remoteUrl;
      }

      return FlipbookProject(
        slug: (cfg['slug'] ?? slug).toString(),
        title: (cfg['title'] ?? _humanizeSlug(slug)).toString(),
        studio: (cfg['studio'] ?? 'Lakshu Trendz Cinematography').toString(),
        source: source,
        sheetCount: sheets.length,
        hasCover: hasCover,
        coverFrontUrl: frontUrl,
        coverBackUrl: backUrl,
        sheets: sheets,
        active: active,
        updatedAt: updatedAt,
        manifestLoaded: true,
      );
    } catch (_) {
      return null;
    }
  }

  static String _humanizeSlug(String slug) {
    return slug
        .replaceAll(RegExp(r'[-_]+'), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  void dispose() {
    _http.close();
  }
}
