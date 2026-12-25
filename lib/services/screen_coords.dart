import 'dart:ui';

class NormalizedPoint {
  const NormalizedPoint({
    required this.nx,
    required this.ny,
    this.pixelX,
    this.pixelY,
    required this.insideImage,
  });

  /// Normalized coordinates in [0.0, 1.0] relative to the actual rendered image content.
  final double nx;
  final double ny;
  final int? pixelX;
  final int? pixelY;
  final bool insideImage;

  Map<String, dynamic> toPayload() {
    return {
      'x': double.parse(nx.toStringAsFixed(5)),
      'y': double.parse(ny.toStringAsFixed(5)),
      if (pixelX != null) 'px': pixelX,
      if (pixelY != null) 'py': pixelY,
    };
  }
}

/// Computes the exact image rectangle inside a viewport using BoxFit.contain,
/// accurately accounting for letterboxing (horizontal or vertical black bars).
Rect computeContainedImageRect({
  required Size viewportSize,
  required Size imageSize,
}) {
  if (viewportSize.width <= 0 ||
      viewportSize.height <= 0 ||
      imageSize.width <= 0 ||
      imageSize.height <= 0) {
    return Rect.zero;
  }

  final viewAspect = viewportSize.width / viewportSize.height;
  final imgAspect = imageSize.width / imageSize.height;

  double renderW;
  double renderH;
  double offsetX;
  double offsetY;

  if (imgAspect > viewAspect) {
    // Letterboxed top and bottom
    renderW = viewportSize.width;
    renderH = viewportSize.width / imgAspect;
    offsetX = 0;
    offsetY = (viewportSize.height - renderH) / 2.0;
  } else {
    // Pillarboxed left and right
    renderH = viewportSize.height;
    renderW = viewportSize.height * imgAspect;
    offsetX = (viewportSize.width - renderW) / 2.0;
    offsetY = 0;
  }

  return Rect.fromLTWH(offsetX, offsetY, renderW, renderH);
}

/// Maps a local tap/drag coordinate inside the un-transformed image child
/// (after InteractiveViewer's `toScene` transform) to normalized [0..1] PC coordinates.
NormalizedPoint mapScenePointToRemote({
  required Offset scenePoint,
  required Size viewportSize,
  required Size imageSize,
  int remoteWidth = 0,
  int remoteHeight = 0,
}) {
  final rect = computeContainedImageRect(
    viewportSize: viewportSize,
    imageSize: imageSize,
  );
  if (rect.width <= 0 || rect.height <= 0) {
    return const NormalizedPoint(nx: 0, ny: 0, insideImage: false);
  }

  final inside = rect.contains(scenePoint);
  final rawX = (scenePoint.dx - rect.left) / rect.width;
  final rawY = (scenePoint.dy - rect.top) / rect.height;
  final nx = rawX.clamp(0.0, 1.0);
  final ny = rawY.clamp(0.0, 1.0);

  final effectiveW = remoteWidth > 0 ? remoteWidth : imageSize.width.round();
  final effectiveH = remoteHeight > 0 ? remoteHeight : imageSize.height.round();

  return NormalizedPoint(
    nx: nx,
    ny: ny,
    pixelX: effectiveW > 0 ? (nx * effectiveW).round() : null,
    pixelY: effectiveH > 0 ? (ny * effectiveH).round() : null,
    insideImage: inside,
  );
}
