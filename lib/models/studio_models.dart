/// Typed models for THAANVI Mobile Studio Pro.
/// Never invents fake success values: missing fields stay null/empty honestly.

enum ConnectionMode { tailscale, lan, custom }

class ConnectionConfig {
  const ConnectionConfig({
    this.tailscaleIp = '',
    this.lanIp = '',
    this.customHost = '',
    this.port = 8765,
    this.token = '',
    this.preferredMode = ConnectionMode.tailscale,
  });

  final String tailscaleIp;
  final String lanIp;
  final String customHost;
  final int port;
  final String token;
  final ConnectionMode preferredMode;

  /// Returns the normalized base URL (never embeds tokens in query params).
  String get activeBaseUrl {
    String raw;
    switch (preferredMode) {
      case ConnectionMode.tailscale:
        raw = tailscaleIp.trim().isNotEmpty
            ? tailscaleIp.trim()
            : (lanIp.trim().isNotEmpty ? lanIp.trim() : customHost.trim());
      case ConnectionMode.lan:
        raw = lanIp.trim().isNotEmpty
            ? lanIp.trim()
            : (tailscaleIp.trim().isNotEmpty ? tailscaleIp.trim() : customHost.trim());
      case ConnectionMode.custom:
        raw = customHost.trim().isNotEmpty
            ? customHost.trim()
            : (tailscaleIp.trim().isNotEmpty ? tailscaleIp.trim() : lanIp.trim());
    }
    if (raw.isEmpty) return '';
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    while (raw.endsWith('/')) {
      raw = raw.substring(0, raw.length - 1);
    }
    final parsed = Uri.tryParse(raw);
    if (parsed == null) return '';
    if (!parsed.hasPort && port > 0 && port <= 65535) {
      return parsed.replace(port: port).toString();
    }
    return parsed.toString();
  }

  bool get isConfigured => activeBaseUrl.isNotEmpty;

  String get displayAddress {
    final url = activeBaseUrl;
    return url.isEmpty ? 'Not configured' : url;
  }

  ConnectionConfig copyWith({
    String? tailscaleIp,
    String? lanIp,
    String? customHost,
    int? port,
    String? token,
    ConnectionMode? preferredMode,
  }) {
    return ConnectionConfig(
      tailscaleIp: tailscaleIp ?? this.tailscaleIp,
      lanIp: lanIp ?? this.lanIp,
      customHost: customHost ?? this.customHost,
      port: port ?? this.port,
      token: token ?? this.token,
      preferredMode: preferredMode ?? this.preferredMode,
    );
  }
}

class LiveScreenSettings {
  const LiveScreenSettings({
    this.quality = 65,
    this.intervalMs = 600,
    this.width = 1280,
  });

  final int quality;
  final int intervalMs;
  final int width;

  LiveScreenSettings copyWith({int? quality, int? intervalMs, int? width}) {
    return LiveScreenSettings(
      quality: (quality ?? this.quality).clamp(20, 95),
      intervalMs: (intervalMs ?? this.intervalMs).clamp(150, 5000),
      width: (width ?? this.width).clamp(480, 1920),
    );
  }
}

class UiPreferences {
  const UiPreferences({
    this.voiceLocale = 'ta_IN',
    this.ttsEnabled = true,
    this.voiceManualStop = true,
    this.voiceTargetMode = 'auto',
    this.compactCards = false,
    this.lastProjectId = '',
    this.lastPhotoFolder = '',
    this.lastPsdFolder = '',
    this.screenSettings = const LiveScreenSettings(),
  });

  final String voiceLocale;
  final bool ttsEnabled;
  final bool voiceManualStop;
  final String voiceTargetMode;
  final bool compactCards;
  final String lastProjectId;
  final String lastPhotoFolder;
  final String lastPsdFolder;
  final LiveScreenSettings screenSettings;

  UiPreferences copyWith({
    String? voiceLocale,
    bool? ttsEnabled,
    bool? voiceManualStop,
    String? voiceTargetMode,
    bool? compactCards,
    String? lastProjectId,
    String? lastPhotoFolder,
    String? lastPsdFolder,
    LiveScreenSettings? screenSettings,
  }) {
    return UiPreferences(
      voiceLocale: voiceLocale ?? this.voiceLocale,
      ttsEnabled: ttsEnabled ?? this.ttsEnabled,
      voiceManualStop: voiceManualStop ?? this.voiceManualStop,
      voiceTargetMode: voiceTargetMode ?? this.voiceTargetMode,
      compactCards: compactCards ?? this.compactCards,
      lastProjectId: lastProjectId ?? this.lastProjectId,
      lastPhotoFolder: lastPhotoFolder ?? this.lastPhotoFolder,
      lastPsdFolder: lastPsdFolder ?? this.lastPsdFolder,
      screenSettings: screenSettings ?? this.screenSettings,
    );
  }
}

class ApiCapabilities {
  const ApiCapabilities({
    this.supportsV2Api = false,
    this.legacyOnly = false,
    this.serverVersion = '',
    this.pcName = '',
  });

  final bool supportsV2Api;
  final bool legacyOnly;
  final String serverVersion;
  final String pcName;
}

class ProjectInfo {
  const ProjectInfo({
    required this.id,
    required this.name,
    this.path = '',
    this.albumSize = '',
    this.eventType = '',
    this.currentSheet = 0,
    this.totalSheets = 0,
    this.traditionalCount = 0,
    this.candidCount = 0,
    this.usedCount = 0,
    this.psdTemplate = '',
    this.outputFolder = '',
    this.photoFolder = '',
    this.candidFolder = '',
    this.psdFolder = '',
    this.isActive = false,
  });

  final String id;
  final String name;
  final String path;
  final String albumSize;
  final String eventType;
  final int currentSheet;
  final int totalSheets;
  final int traditionalCount;
  final int candidCount;
  final int usedCount;
  final String psdTemplate;
  final String outputFolder;
  final String photoFolder;
  final String candidFolder;
  final String psdFolder;
  final bool isActive;

  factory ProjectInfo.fromJson(Map<String, dynamic> j) {
    final pth = (j['path'] ?? '').toString();
    return ProjectInfo(
      id: (j['id'] ?? j['project_id'] ?? (pth.isNotEmpty ? pth : j['name']) ?? '').toString(),
      name: (j['name'] ?? j['project_name'] ?? 'Untitled Project').toString(),
      path: pth,
      albumSize: (j['album_size'] ?? j['size'] ?? '').toString(),
      eventType: (j['event_type'] ?? j['event'] ?? '').toString(),
      currentSheet: _asInt(j['current_sheet'] ?? j['sheet']),
      totalSheets: _asInt(j['total_sheets'] ?? j['sheet_count']),
      traditionalCount: _asInt(j['traditional_count'] ?? j['trad_count'] ?? j['traditional_photos']),
      candidCount: _asInt(j['candid_count'] ?? j['candid_photos']),
      usedCount: _asInt(j['used_count']),
      psdTemplate: (j['psd_template'] ?? j['template'] ?? '').toString(),
      outputFolder: (j['output_folder'] ?? j['output_path'] ?? '').toString(),
      photoFolder: (j['photo_folder'] ?? j['trad_folder'] ?? '').toString(),
      candidFolder: (j['candid_folder'] ?? '').toString(),
      psdFolder: (j['psd_folder'] ?? '').toString(),
      isActive: j['active'] == true || j['is_active'] == true || j['current'] == true,
    );
  }
}

class PhotoItem {
  const PhotoItem({
    required this.id,
    required this.filename,
    required this.path,
    required this.category,
    this.endingNumber = '',
    this.thumbnailUrl = '',
    this.folder = '',
    this.width = 0,
    this.height = 0,
    this.orientation = '',
    this.isGroup = false,
    this.isCandid = false,
  });

  final String id;
  final String filename;
  final String path;
  final String category; // 'traditional' or 'candid'
  final String endingNumber;
  final String thumbnailUrl;
  final String folder;
  final int width;
  final int height;
  final String orientation; // 'H', 'V', 'S', or ''
  final bool isGroup;
  final bool isCandid;

  String get displayEnding {
    if (endingNumber.isNotEmpty) return endingNumber;
    final match = RegExp(r'(\d{3,6})(?=\.[^.]+$)').firstMatch(filename);
    return match?.group(1) ?? '';
  }

  /// Normalized orientation code ('H', 'V', 'S', or '').
  String get orientCode {
    final o = orientation.trim().toUpperCase();
    if (o.startsWith('H') || o.startsWith('L')) return 'H';
    if (o.startsWith('V') || o.startsWith('P')) return 'V';
    if (o.startsWith('S')) return 'S';
    if (width > 0 && height > 0) {
      final r = width / height;
      if (r > 1.06) return 'H';
      if (r < 0.94) return 'V';
      return 'S';
    }
    return '';
  }

  bool get effectiveCandid => isCandid || category == 'candid' || path.toLowerCase().contains('candid');

  bool get effectiveGroup =>
      isGroup ||
      RegExp(r'(^|[\s_\-\.])(group|grp|family|fam|stage|crowd|team)($|[\s_\-\.0-9])', caseSensitive: false)
          .hasMatch(filename);

  factory PhotoItem.fromJson(Map<String, dynamic> j, {String defaultCategory = 'traditional'}) {
    final filename = (j['filename'] ?? j['name'] ?? '').toString();
    final path = (j['full_path'] ?? j['file_path'] ?? j['abs_path'] ?? j['path'] ?? j['ref'] ?? j['id'] ?? filename).toString();
    final rawThumb = (j['thumbnail_url'] ?? j['thumb_url'] ?? j['thumbnail'] ?? j['thumb'] ?? j['preview_url'] ?? '').toString().trim();
    final effectiveThumb = rawThumb.isNotEmpty
        ? rawThumb
        : (path.isNotEmpty ? '/api/thumb?path=${Uri.encodeQueryComponent(path)}' : '');
    final cat = (j['category'] ?? j['kind'] ?? j['type'] ?? defaultCategory).toString().toLowerCase();
    final isCandidVal = _asBool(j['is_candid']) || cat == 'candid' || path.toLowerCase().contains('candid');
    return PhotoItem(
      id: (j['id'] ?? j['ref'] ?? path).toString(),
      filename: filename,
      path: path,
      category: isCandidVal ? 'candid' : cat,
      endingNumber: (j['ending_number'] ?? j['ending'] ?? j['number'] ?? '').toString(),
      thumbnailUrl: effectiveThumb,
      folder: (j['folder'] ?? '').toString(),
      width: _asInt(j['width'] ?? j['w']),
      height: _asInt(j['height'] ?? j['h']),
      orientation: (j['orientation'] ?? j['orient'] ?? '').toString(),
      isGroup: _asBool(j['is_group']),
      isCandid: isCandidVal,
    );
  }
}

class PsdItem {
  const PsdItem({
    required this.id,
    required this.filename,
    required this.path,
    this.albumSize = '',
    this.frameCount = 0,
    this.folder = '',
    this.thumbnailUrl = '',
  });

  final String id;
  final String filename;
  final String path;
  final String albumSize;
  final int frameCount;
  final String folder;
  final String thumbnailUrl;

  factory PsdItem.fromJson(Map<String, dynamic> j) {
    final filename = (j['filename'] ?? j['name'] ?? '').toString();
    final path = (j['full_path'] ?? j['file_path'] ?? j['abs_path'] ?? j['path'] ?? j['ref'] ?? j['id'] ?? filename).toString();
    final rawThumb = (j['thumbnail_url'] ?? j['thumb_url'] ?? j['thumbnail'] ?? j['thumb'] ?? j['preview_url'] ?? '').toString().trim();
    final effectiveThumb = rawThumb.isNotEmpty
        ? rawThumb
        : (path.isNotEmpty ? '/api/thumb?path=${Uri.encodeQueryComponent(path)}&max_side=1200' : '');
    final rawFrames = j['frame_count'] ??
        j['frames'] ??
        j['mask_count'] ??
        j['masks'] ??
        j['slots'] ??
        j['placeholders'] ??
        j['max_photos'] ??
        j['photo_count'];
    final frameCount = rawFrames is List ? rawFrames.length : _asInt(rawFrames);
    return PsdItem(
      id: (j['id'] ?? j['ref'] ?? path).toString(),
      filename: filename,
      path: path,
      albumSize: (j['album_size'] ?? j['size'] ?? '').toString(),
      frameCount: frameCount,
      folder: (j['folder'] ?? j['folder_name'] ?? '').toString(),
      thumbnailUrl: effectiveThumb,
    );
  }
}

class JobItem {
  const JobItem({
    required this.id,
    required this.name,
    required this.status,
    this.currentSheet = '',
    this.progress = 0,
    this.error = '',
    this.message = '',
    this.updatedAt = '',
  });

  final String id;
  final String name;
  final String status; // running, pending, completed, failed, cancelled
  final String currentSheet;
  final double progress; // 0..100
  final String error;
  final String message;
  final String updatedAt;

  bool get isRunning => status == 'running' || status == 'in_progress' || status == 'active';
  bool get isPending => status == 'pending' || status == 'queued';
  bool get isCompleted => status == 'completed' || status == 'done' || status == 'success';
  bool get isFailed => status == 'failed' || status == 'error';
  bool get isCancelled => status == 'cancelled' || status == 'canceled' || status == 'stopped';

  factory JobItem.fromJson(Map<String, dynamic> j) {
    final rawProg = j['progress'] ?? j['percent'] ?? 0;
    double prog = 0;
    if (rawProg is num) {
      prog = rawProg.toDouble();
      if (prog > 0 && prog <= 1.0 && j['percent'] == null) {
        // Leave small integer percentages alone unless clearly 0..1 float
        if (rawProg is double) prog = prog * 100.0;
      }
    } else {
      prog = double.tryParse(rawProg.toString()) ?? 0;
    }
    return JobItem(
      id: (j['job_id'] ?? j['id'] ?? '').toString(),
      name: (j['name'] ?? j['action'] ?? j['command'] ?? 'Studio Job').toString(),
      status: (j['status'] ?? j['state'] ?? 'pending').toString().toLowerCase(),
      currentSheet: (j['current_sheet'] ?? j['sheet'] ?? '').toString(),
      progress: prog.clamp(0, 100),
      error: (j['error'] ?? j['error_message'] ?? '').toString(),
      message: (j['message'] ?? j['detail'] ?? '').toString(),
      updatedAt: (j['updated_at'] ?? j['timestamp'] ?? '').toString(),
    );
  }
}

class VoiceResult {
  const VoiceResult({
    required this.ok,
    required this.status,
    required this.replyTamil,
    this.replyEnglish = '',
    this.action = '',
    this.actionId = '',
    this.jobId = '',
    this.requiresConfirmation = false,
    this.confirmId = '',
    this.targetKey = '',
    this.confirmPrompt = '',
    this.usedLegacyFallback = false,
  });

  final bool ok;
  final String status;
  final String replyTamil;
  final String replyEnglish;
  final String action;
  final String actionId;
  final String jobId;
  final bool requiresConfirmation;
  final String confirmId;
  final String targetKey;
  final String confirmPrompt;
  final bool usedLegacyFallback;

  factory VoiceResult.fromJson(Map<String, dynamic> j) {
    final okVal = j['ok'];
    final statusStr = (j['status'] ?? (okVal == false ? 'failed' : 'ok')).toString();
    final lowerStatus = statusStr.toLowerCase();
    final ok = okVal is bool
        ? okVal
        : (lowerStatus != 'error' && lowerStatus != 'failed');
    final confirm = j['confirm'] is Map ? Map<String, dynamic>.from(j['confirm'] as Map) : null;
    final needsConfirm = j['requires_confirmation'] == true ||
        lowerStatus == 'confirm_required' ||
        lowerStatus == 'needs_confirmation' ||
        confirm != null;
    return VoiceResult(
      ok: ok,
      status: statusStr,
      replyTamil: (j['reply_tamil'] ?? j['reply'] ?? j['message'] ?? '').toString(),
      replyEnglish: (j['reply_en'] ?? j['message'] ?? '').toString(),
      action: (j['action'] ?? j['command'] ?? j['action_id'] ?? '').toString(),
      actionId: (j['action_id'] ?? j['action'] ?? j['command'] ?? '').toString(),
      jobId: (j['job_id'] ?? '').toString(),
      requiresConfirmation: needsConfirm,
      confirmId: (j['confirm_id'] ?? confirm?['id'] ?? '').toString(),
      targetKey: (j['target_key'] ?? confirm?['target_key'] ?? '').toString(),
      confirmPrompt: (j['confirm_prompt'] ?? confirm?['prompt'] ?? j['reply_tamil'] ?? '').toString(),
    );
  }
}

class ServerStatusSnapshot {
  const ServerStatusSnapshot({
    required this.connected,
    this.pcName = '',
    this.serverVersion = '',
    this.photoshopRunning = false,
    this.activeDocument = '',
    this.currentProject,
    this.currentJob,
    this.pendingJobs = const [],
    this.completedJobs = const [],
    this.failedJobs = const [],
    this.legacyOnly = false,
    this.message = '',
    this.checkedAt,
  });

  final bool connected;
  final String pcName;
  final String serverVersion;
  final bool photoshopRunning;
  final String activeDocument;
  final ProjectInfo? currentProject;
  final JobItem? currentJob;
  final List<JobItem> pendingJobs;
  final List<JobItem> completedJobs;
  final List<JobItem> failedJobs;
  final bool legacyOnly;
  final String message;
  final DateTime? checkedAt;
}

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

bool _asBool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = v?.toString().trim().toLowerCase() ?? '';
  return s == 'true' || s == '1' || s == 'yes';
}
