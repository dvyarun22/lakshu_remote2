import 'dart:io';

/// Display mode for the private in-app 3D Album Flipbook showcase.
enum FlipbookViewMode {
  /// Automatic: straight (portrait) -> 16:24 view, horizontal (landscape) -> 12:36 full spread.
  auto,

  /// Always 16:24 (2:3 vertical) portrait presentation.
  ratio16x24,

  /// Always 12:36 (3:1 panoramic) full double-page spread.
  ratio12x36,
}

/// Source origin of a flipbook project.
enum FlipbookSource {
  offline,
  cloud,
  pc,
}

class FlipbookSheet {
  const FlipbookSheet({
    required this.index,
    required this.label,
    required this.file,
    this.remoteUrl = '',
    this.localPath = '',
    this.hash = '',
  });

  final int index;
  final String label;
  final String file;
  final String remoteUrl;
  final String localPath;
  final String hash;

  bool get hasLocalFile => localPath.isNotEmpty && File(localPath).existsSync();

  FlipbookSheet copyWith({
    int? index,
    String? label,
    String? file,
    String? remoteUrl,
    String? localPath,
    String? hash,
  }) {
    return FlipbookSheet(
      index: index ?? this.index,
      label: label ?? this.label,
      file: file ?? this.file,
      remoteUrl: remoteUrl ?? this.remoteUrl,
      localPath: localPath ?? this.localPath,
      hash: hash ?? this.hash,
    );
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        'label': label,
        'file': file,
        'remote_url': remoteUrl,
        'local_path': localPath,
        'hash': hash,
      };

  factory FlipbookSheet.fromJson(Map<String, dynamic> j) {
    final idx = j['index'] is int
        ? j['index'] as int
        : (int.tryParse('${j['index'] ?? 0}') ?? 0);
    final file = (j['file'] ?? j['filename'] ?? '').toString();
    return FlipbookSheet(
      index: idx,
      label: (j['label'] ?? (idx > 0 ? 'Sheet ${idx.toString().padLeft(3, '0')}' : file)).toString(),
      file: file,
      remoteUrl: (j['remote_url'] ?? j['url'] ?? '').toString(),
      localPath: (j['local_path'] ?? '').toString(),
      hash: (j['hash'] ?? '').toString(),
    );
  }
}

class FlipbookProject {
  const FlipbookProject({
    required this.slug,
    required this.title,
    this.studio = 'Lakshu Trendz Cinematography',
    this.source = FlipbookSource.cloud,
    this.sheetCount = 0,
    this.hasCover = false,
    this.coverFrontUrl = '',
    this.coverBackUrl = '',
    this.coverFrontLocal = '',
    this.coverBackLocal = '',
    this.sheets = const [],
    this.active = true,
    this.offlineSaved = false,
    this.cachedSheetCount = 0,
    this.updatedAt = '',
    this.localDir = '',
    this.manifestLoaded = false,
  });

  final String slug;
  final String title;
  final String studio;
  final FlipbookSource source;
  final int sheetCount;
  final bool hasCover;
  final String coverFrontUrl;
  final String coverBackUrl;
  final String coverFrontLocal;
  final String coverBackLocal;
  final List<FlipbookSheet> sheets;

  /// Whether the client link is active. Owner can ALWAYS view privately even when false.
  final bool active;
  final bool offlineSaved;
  final int cachedSheetCount;
  final String updatedAt;
  final String localDir;
  final bool manifestLoaded;

  int get effectiveSheetCount => sheets.isNotEmpty ? sheets.length : sheetCount;

  bool get isOfflineReady => offlineSaved && (cachedSheetCount > 0 || sheets.any((s) => s.localPath.isNotEmpty));

  String get previewThumbUrl {
    if (coverFrontUrl.isNotEmpty) return coverFrontUrl;
    if (sheets.isNotEmpty && sheets.first.remoteUrl.isNotEmpty) return sheets.first.remoteUrl;
    return '';
  }

  String get previewThumbLocal {
    if (coverFrontLocal.isNotEmpty) return coverFrontLocal;
    if (sheets.isNotEmpty && sheets.first.localPath.isNotEmpty) return sheets.first.localPath;
    return '';
  }

  /// Resolves the active display ratio from device orientation and selected mode.
  static bool isRatio16x24({
    required FlipbookViewMode mode,
    required bool isLandscapeDevice,
  }) {
    switch (mode) {
      case FlipbookViewMode.ratio16x24:
        return true;
      case FlipbookViewMode.ratio12x36:
        return false;
      case FlipbookViewMode.auto:
        return !isLandscapeDevice;
    }
  }

  FlipbookProject copyWith({
    String? slug,
    String? title,
    String? studio,
    FlipbookSource? source,
    int? sheetCount,
    bool? hasCover,
    String? coverFrontUrl,
    String? coverBackUrl,
    String? coverFrontLocal,
    String? coverBackLocal,
    List<FlipbookSheet>? sheets,
    bool? active,
    bool? offlineSaved,
    int? cachedSheetCount,
    String? updatedAt,
    String? localDir,
    bool? manifestLoaded,
  }) {
    return FlipbookProject(
      slug: slug ?? this.slug,
      title: title ?? this.title,
      studio: studio ?? this.studio,
      source: source ?? this.source,
      sheetCount: sheetCount ?? this.sheetCount,
      hasCover: hasCover ?? this.hasCover,
      coverFrontUrl: coverFrontUrl ?? this.coverFrontUrl,
      coverBackUrl: coverBackUrl ?? this.coverBackUrl,
      coverFrontLocal: coverFrontLocal ?? this.coverFrontLocal,
      coverBackLocal: coverBackLocal ?? this.coverBackLocal,
      sheets: sheets ?? this.sheets,
      active: active ?? this.active,
      offlineSaved: offlineSaved ?? this.offlineSaved,
      cachedSheetCount: cachedSheetCount ?? this.cachedSheetCount,
      updatedAt: updatedAt ?? this.updatedAt,
      localDir: localDir ?? this.localDir,
      manifestLoaded: manifestLoaded ?? this.manifestLoaded,
    );
  }

  Map<String, dynamic> toJson() => {
        'slug': slug,
        'title': title,
        'studio': studio,
        'source': source.name,
        'sheet_count': effectiveSheetCount,
        'has_cover': hasCover,
        'cover_front_url': coverFrontUrl,
        'cover_back_url': coverBackUrl,
        'cover_front_local': coverFrontLocal,
        'cover_back_local': coverBackLocal,
        'sheets': sheets.map((s) => s.toJson()).toList(),
        'active': active,
        'offline_saved': offlineSaved,
        'cached_sheet_count': cachedSheetCount,
        'updated_at': updatedAt,
        'local_dir': localDir,
        'manifest_loaded': manifestLoaded,
      };

  factory FlipbookProject.fromJson(Map<String, dynamic> j) {
    final rawSheets = j['sheets'];
    final parsedSheets = rawSheets is List
        ? rawSheets
            .whereType<Map>()
            .map((m) => FlipbookSheet.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const <FlipbookSheet>[];
    final srcName = (j['source'] ?? 'cloud').toString();
    final src = FlipbookSource.values.firstWhere(
      (v) => v.name == srcName,
      orElse: () => FlipbookSource.cloud,
    );
    return FlipbookProject(
      slug: (j['slug'] ?? j['project_id'] ?? '').toString(),
      title: (j['title'] ?? j['slug'] ?? 'Album').toString(),
      studio: (j['studio'] ?? 'Lakshu Trendz Cinematography').toString(),
      source: src,
      sheetCount: j['sheet_count'] is int
          ? j['sheet_count'] as int
          : (int.tryParse('${j['sheet_count'] ?? parsedSheets.length}') ?? parsedSheets.length),
      hasCover: j['has_cover'] == true,
      coverFrontUrl: (j['cover_front_url'] ?? '').toString(),
      coverBackUrl: (j['cover_back_url'] ?? '').toString(),
      coverFrontLocal: (j['cover_front_local'] ?? '').toString(),
      coverBackLocal: (j['cover_back_local'] ?? '').toString(),
      sheets: parsedSheets,
      active: j['active'] != false,
      offlineSaved: j['offline_saved'] == true,
      cachedSheetCount: j['cached_sheet_count'] is int
          ? j['cached_sheet_count'] as int
          : (int.tryParse('${j['cached_sheet_count'] ?? 0}') ?? 0),
      updatedAt: (j['updated_at'] ?? '').toString(),
      localDir: (j['local_dir'] ?? '').toString(),
      manifestLoaded: j['manifest_loaded'] == true || parsedSheets.isNotEmpty,
    );
  }
}

/// Ordered page slots used by the 3D Flipbook viewer.
class FlipbookPageItem {
  const FlipbookPageItem({
    required this.title,
    required this.subtitle,
    this.isCoverFront = false,
    this.isCoverBack = false,
    this.sheet,
    this.remoteUrl = '',
    this.localPath = '',
    this.halfSlice, // null = full sheet, 0 = left half, 1 = right half
  });

  final String title;
  final String subtitle;
  final bool isCoverFront;
  final bool isCoverBack;
  final FlipbookSheet? sheet;
  final String remoteUrl;
  final String localPath;
  final int? halfSlice;
}
