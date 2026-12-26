import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/studio_models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.isEndpointMissing = false, this.isAuthError = false});

  final String message;
  final int? statusCode;
  final bool isEndpointMissing;
  final bool isAuthError;

  @override
  String toString() => message;
}

/// Real HTTP client for THAANVI Album Studio PC Server.
/// - Always sends authentication in `X-Token` HTTP header (never in URL query params).
/// - Preserves legacy `GET /ping` and `POST /cmd` compatibility.
/// - Never returns fake success responses when endpoints are missing or offline.
class StudioApiClient {
  StudioApiClient({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;
  ConnectionConfig _config = const ConnectionConfig();

  ConnectionConfig get config => _config;

  void updateConfig(ConnectionConfig cfg) {
    _config = cfg;
  }

  /// Exposed so authenticated Image.network thumbnails can use headers safely.
  Map<String, String> authHeaders({bool jsonBody = false}) {
    final headers = <String, String>{};
    if (_config.token.trim().isNotEmpty) {
      headers['X-Token'] = _config.token.trim();
    }
    if (jsonBody) {
      headers['Content-Type'] = 'application/json';
    }
    return headers;
  }

  Uri resolveUri(String path, [Map<String, String>? query]) {
    final base = _config.activeBaseUrl;
    if (base.isEmpty) {
      throw ApiException('PC IP address is not configured. Open Settings first.');
    }
    // Safety invariant: never allow token in query parameters.
    final safeQuery = <String, String>{};
    if (query != null) {
      for (final entry in query.entries) {
        final k = entry.key.toLowerCase();
        if (k == 'token' || k == 'x-token' || k == 'pin') continue;
        safeQuery[entry.key] = entry.value;
      }
    }
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.tryParse('$base$normalizedPath');
    if (uri == null) {
      throw ApiException('Invalid PC server URL: $base$normalizedPath');
    }
    return safeQuery.isEmpty ? uri : uri.replace(queryParameters: safeQuery);
  }

  /// Resolves a thumbnail/image path returned by the server (relative or absolute).
  Uri? resolveMediaUri(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return null;
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return Uri.tryParse(clean);
    }
    final base = _config.activeBaseUrl;
    if (base.isEmpty) return null;
    final normalized = clean.startsWith('/') ? clean : '/$clean';
    return Uri.tryParse('$base$normalized');
  }

  /// Checks `GET /api/status` first, falling back honestly to legacy `GET /ping`.
  Future<ServerStatusSnapshot> fetchStatus() async {
    try {
      final res = await _request('GET', '/api/status', timeout: const Duration(seconds: 6));
      final body = _decodeJsonMap(res.body);
      final currentProject = body['project'] is Map
          ? ProjectInfo.fromJson(Map<String, dynamic>.from(body['project'] as Map))
          : (body['current_project'] is Map
              ? ProjectInfo.fromJson(Map<String, dynamic>.from(body['current_project'] as Map))
              : null);

      final jobsMap = body['jobs'] is Map ? Map<String, dynamic>.from(body['jobs'] as Map) : null;
      final currentJob = body['current_job'] is Map
          ? JobItem.fromJson(Map<String, dynamic>.from(body['current_job'] as Map))
          : (jobsMap?['current'] is Map
              ? JobItem.fromJson(Map<String, dynamic>.from(jobsMap!['current'] as Map))
              : null);

      final rawDoc = body['active_document'] ?? body['document'];
      final activeDoc = rawDoc is Map
          ? (rawDoc['document'] ?? rawDoc['name'] ?? '').toString()
          : (rawDoc ?? '').toString();

      return ServerStatusSnapshot(
        connected: true,
        pcName: (body['pc_name'] ?? body['hostname'] ?? body['host'] ?? '').toString(),
        serverVersion: (body['version'] ?? body['server_version'] ?? '').toString(),
        photoshopRunning: body['photoshop_running'] == true || body['photoshop'] == true,
        activeDocument: activeDoc,
        currentProject: currentProject,
        currentJob: currentJob,
        pendingJobs: _parseJobList(jobsMap?['pending'] ?? body['pending_jobs']),
        completedJobs: _parseJobList(jobsMap?['completed'] ?? body['completed_jobs']),
        failedJobs: _parseJobList(jobsMap?['failed'] ?? body['failed_jobs']),
        legacyOnly: false,
        message: (body['message'] ?? 'Studio Pro API connected').toString(),
        checkedAt: DateTime.now(),
      );
    } on ApiException catch (e) {
      if (!e.isEndpointMissing) rethrow;
      // Legacy fallback: original Lakshu Studio server exposes GET /ping
      final pingRes = await _request('GET', '/ping', timeout: const Duration(seconds: 5));
      if (pingRes.statusCode == 200) {
        return ServerStatusSnapshot(
          connected: true,
          legacyOnly: true,
          message: 'Connected (Legacy /ping & /cmd mode). Upgrade PC server for Studio Pro APIs.',
          checkedAt: DateTime.now(),
        );
      }
      throw e;
    }
  }

  /// Legacy-compatible command endpoint (`POST /cmd`).
  /// Preserves Auto PSD, Place in PS, Build All Sheets, Save PSD+JPG, Undo, One-Click Album.
  Future<Map<String, dynamic>> sendLegacyCommand(String command, {String text = ''}) async {
    final res = await _request(
      'POST',
      '/cmd',
      body: {'command': command, 'text': text},
      timeout: const Duration(seconds: 20),
    );
    return _decodeJsonMap(res.body);
  }

  /// Sends a Studio Pro action (`POST /action`), falling back to `POST /cmd`
  /// ONLY for legacy-supported commands when `/action` returns 404.
  Future<Map<String, dynamic>> postAction(
    String action, {
    Map<String, dynamic>? params,
    bool allowLegacyFallback = false,
    String legacyCommand = '',
  }) async {
    final payload = <String, dynamic>{
      'action': action,
      if (params != null && params.isNotEmpty) 'params': params,
    };
    try {
      final res = await _request(
        'POST',
        '/action',
        body: payload,
        timeout: const Duration(seconds: 25),
      );
      return _decodeJsonMap(res.body);
    } on ApiException catch (e) {
      if (e.isEndpointMissing && allowLegacyFallback) {
        final cmd = legacyCommand.isNotEmpty ? legacyCommand : action;
        return sendLegacyCommand(cmd, text: params?['text']?.toString() ?? '');
      }
      rethrow;
    }
  }

  /// Sends Tamil / Tanglish / English voice text to `POST /voice`.
  Future<VoiceResult> sendVoice(String text, {String locale = 'ta_IN'}) async {
    final res = await _request(
      'POST',
      '/voice',
      body: {'text': text, 'locale': locale},
      timeout: const Duration(seconds: 25),
    );
    final map = _decodeJsonMap(res.body);
    return VoiceResult.fromJson(map);
  }

  /// Confirms or rejects a pending destructive/interactive action via `POST /confirm`.
  Future<Map<String, dynamic>> sendConfirm({
    required String confirmId,
    required bool approved,
    String actionId = '',
    String targetKey = '',
    String note = '',
  }) async {
    final res = await _request(
      'POST',
      '/confirm',
      body: {
        if (actionId.isNotEmpty) 'action_id': actionId,
        'confirm_id': confirmId,
        if (targetKey.isNotEmpty) 'target_key': targetKey,
        'approved': approved,
        if (note.isNotEmpty) 'note': note,
      },
      timeout: const Duration(seconds: 20),
    );
    return _decodeJsonMap(res.body);
  }

  /// Fetches projects from `GET /api/projects`.
  Future<List<ProjectInfo>> fetchProjects() async {
    final res = await _request('GET', '/api/projects', timeout: const Duration(seconds: 10));
    final items = _extractList(res.body, const ['projects', 'items', 'data']);
    return items.map(ProjectInfo.fromJson).toList();
  }

  /// Fetches permitted photos from `GET /api/photos`.
  Future<PhotoBrowseResponse> fetchPhotos({
    String folder = '',
    String category = '',
    String search = '',
  }) async {
    final q = <String, String>{};
    if (folder.isNotEmpty) q['folder'] = folder;
    if (category.isNotEmpty) {
      final low = category.toLowerCase();
      if (low == 'all') {
        q['kind'] = 'all';
      } else {
        q['kind'] = low.startsWith('cand') ? 'candid' : 'trad';
      }
    }
    if (search.isNotEmpty) q['q'] = search;
    final res = await _request(
      'GET',
      '/api/photos',
      query: q,
      timeout: const Duration(seconds: 12),
    );
    final decoded = _tryDecode(res.body);
    final folders = <String>[];
    if (decoded is Map && decoded['folders'] is List) {
      for (final f in decoded['folders'] as List) {
        folders.add(f.toString());
      }
    }
    final rawPhotos = _extractList(res.body, const ['photos', 'items', 'data']);
    final photos = rawPhotos
        .map((j) => PhotoItem.fromJson(j, defaultCategory: category.isEmpty ? 'traditional' : category))
        .toList();
    return PhotoBrowseResponse(photos: photos, folders: folders);
  }

  /// Fetches PSD templates from `GET /api/psd`.
  Future<PsdBrowseResponse> fetchPsds({String folder = '', String search = ''}) async {
    final q = <String, String>{};
    if (folder.isNotEmpty) q['folder'] = folder;
    if (search.isNotEmpty) q['q'] = search;
    final res = await _request(
      'GET',
      '/api/psd',
      query: q,
      timeout: const Duration(seconds: 12),
    );
    final decoded = _tryDecode(res.body);
    final folders = <String>[];
    if (decoded is Map && decoded['folders'] is List) {
      for (final f in decoded['folders'] as List) {
        folders.add(f.toString());
      }
    }
    final rawPsds = _extractList(res.body, const ['psds', 'templates', 'items', 'data']);
    return PsdBrowseResponse(
      psds: rawPsds.map(PsdItem.fromJson).toList(),
      folders: folders,
    );
  }

  /// Fetches a live PC screenshot frame from authenticated `GET /screen?q=&w=`.
  Future<ScreenFrame> fetchScreen(LiveScreenSettings settings) async {
    final uri = resolveUri('/screen', {
      'q': settings.quality.toString(),
      'w': settings.width.toString(),
    });
    final res = await _sendRaw(() => _http.get(uri, headers: authHeaders()).timeout(const Duration(seconds: 6)));
    _throwIfError(res, '/screen');
    final w = int.tryParse(res.headers['x-screen-width'] ?? '') ?? 0;
    final h = int.tryParse(res.headers['x-screen-height'] ?? '') ?? 0;
    return ScreenFrame(
      bytes: res.bodyBytes,
      remoteWidth: w,
      remoteHeight: h,
      capturedAt: DateTime.now(),
    );
  }

  /// Sends remote touch/mouse/keyboard/text event to `POST /touch`.
  Future<void> sendTouch(Map<String, dynamic> payload) async {
    await _request(
      'POST',
      '/touch',
      body: payload,
      timeout: const Duration(seconds: 5),
    );
  }

  /// Lists jobs from `GET /api/jobs`.
  Future<List<JobItem>> fetchJobs() async {
    final res = await _request('GET', '/api/jobs', timeout: const Duration(seconds: 8));
    final items = _extractList(res.body, const ['jobs', 'items', 'data']);
    return items.map(JobItem.fromJson).toList();
  }

  /// Enqueues or runs a studio job via `POST /job`.
  Future<JobItem> createJob(String action, {Map<String, dynamic>? params}) async {
    final res = await _request(
      'POST',
      '/job',
      body: {
        'action': action,
        if (params != null && params.isNotEmpty) 'params': params,
      },
      timeout: const Duration(seconds: 15),
    );
    final map = _decodeJsonMap(res.body);
    final jobMap = map['job'] is Map ? Map<String, dynamic>.from(map['job'] as Map) : map;
    return JobItem.fromJson(jobMap);
  }

  /// Cancels a pending job via `POST /job/{job_id}/cancel`.
  Future<Map<String, dynamic>> cancelJob(String jobId) async {
    final safeId = Uri.encodeComponent(jobId);
    final res = await _request('POST', '/job/$safeId/cancel', body: const {}, timeout: const Duration(seconds: 8));
    return _decodeJsonMap(res.body);
  }

  /// Retries a failed job via `POST /job/{job_id}/retry`.
  Future<Map<String, dynamic>> retryJob(String jobId) async {
    final safeId = Uri.encodeComponent(jobId);
    final res = await _request('POST', '/job/$safeId/retry', body: const {}, timeout: const Duration(seconds: 10));
    return _decodeJsonMap(res.body);
  }

  /// Fetches a single job's status via `GET /job/{job_id}`.
  Future<JobItem> fetchJob(String jobId) async {
    final safeId = Uri.encodeComponent(jobId);
    final res = await _request('GET', '/job/$safeId', timeout: const Duration(seconds: 8));
    final map = _decodeJsonMap(res.body);
    final jobMap = map['job'] is Map ? Map<String, dynamic>.from(map['job'] as Map) : map;
    return JobItem.fromJson(jobMap);
  }

  /// Triggers immediate Emergency Stop via `POST /emergency-stop`.
  Future<Map<String, dynamic>> emergencyStop() async {
    final res = await _request(
      'POST',
      '/emergency-stop',
      body: {'reason': 'mobile_emergency_stop'},
      timeout: const Duration(seconds: 6),
    );
    return _decodeJsonMap(res.body);
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final uri = resolveUri(path, query);
    final res = await _sendRaw(() {
      switch (method) {
        case 'GET':
          return _http.get(uri, headers: authHeaders()).timeout(timeout);
        case 'POST':
          return _http
              .post(
                uri,
                headers: authHeaders(jsonBody: true),
                body: jsonEncode(body ?? const {}),
              )
              .timeout(timeout);
        default:
          throw ApiException('Unsupported HTTP method: $method');
      }
    });
    _throwIfError(res, path);
    return res;
  }

  Future<http.Response> _sendRaw(Future<http.Response> Function() call) async {
    try {
      return await call();
    } on TimeoutException {
      final isTailscale = _config.activeBaseUrl.contains('100.');
      throw ApiException(
        isTailscale
            ? 'Connection timed out. Check that Tailscale is connected on both phone and PC, and Studio server is running.'
            : 'Connection timed out. Check that the PC is online and reachable on this network.',
      );
    } on SocketException catch (e) {
      final isTailscale = _config.activeBaseUrl.contains('100.');
      throw ApiException(
        isTailscale
            ? 'PC unreachable over Tailscale (${e.message}). Verify Tailscale VPN is ON and IP/port match.'
            : 'PC offline or unreachable (${e.message}). Check IP, port, and Windows Firewall.',
      );
    } on http.ClientException catch (e) {
      throw ApiException('Network error: ${e.message}');
    }
  }

  void _throwIfError(http.Response res, String path) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;

    String detail = '';
    final parsed = _tryDecode(res.body);
    if (parsed is Map) {
      detail = (parsed['error'] ?? parsed['detail'] ?? parsed['message'] ?? '').toString();
    } else if (res.body.isNotEmpty && res.body.length < 180) {
      detail = res.body.trim();
    }

    if (res.statusCode == 401 || res.statusCode == 403) {
      throw ApiException(
        detail.isNotEmpty ? 'Authentication failed: $detail' : 'Authentication failed (invalid X-Token PIN). Check Settings.',
        statusCode: res.statusCode,
        isAuthError: true,
      );
    }
    if (res.statusCode == 404 || res.statusCode == 405 || res.statusCode == 501) {
      throw ApiException(
        'Endpoint $path is not implemented on your PC server yet (HTTP ${res.statusCode}).',
        statusCode: res.statusCode,
        isEndpointMissing: true,
      );
    }
    if (res.statusCode >= 500) {
      throw ApiException(
        detail.isNotEmpty ? 'PC Server error (${res.statusCode}): $detail' : 'PC Server error (${res.statusCode}) on $path.',
        statusCode: res.statusCode,
      );
    }
    throw ApiException(
      detail.isNotEmpty ? 'Request failed (${res.statusCode}): $detail' : 'Request failed with HTTP ${res.statusCode} on $path.',
      statusCode: res.statusCode,
    );
  }

  dynamic _tryDecode(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _decodeJsonMap(String raw) {
    if (raw.trim().isEmpty) return <String, dynamic>{};
    final decoded = _tryDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    if (decoded == null) {
      throw ApiException('Invalid JSON response received from PC server.');
    }
    return <String, dynamic>{'data': decoded};
  }

  List<Map<String, dynamic>> _extractList(String raw, List<String> keys) {
    final decoded = _tryDecode(raw);
    List<dynamic>? list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map) {
      for (final k in keys) {
        if (decoded[k] is List) {
          list = decoded[k] as List;
          break;
        }
      }
    } else {
      throw ApiException('Invalid list response received from PC server.');
    }
    if (list == null) return const [];
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  List<JobItem> _parseJobList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => JobItem.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  void dispose() {
    _http.close();
  }
}

class PhotoBrowseResponse {
  const PhotoBrowseResponse({required this.photos, required this.folders});
  final List<PhotoItem> photos;
  final List<String> folders;
}

class PsdBrowseResponse {
  const PsdBrowseResponse({required this.psds, required this.folders});
  final List<PsdItem> psds;
  final List<String> folders;
}

class ScreenFrame {
  const ScreenFrame({
    required this.bytes,
    required this.remoteWidth,
    required this.remoteHeight,
    required this.capturedAt,
  });

  final Uint8List bytes;
  final int remoteWidth;
  final int remoteHeight;
  final DateTime capturedAt;
}
