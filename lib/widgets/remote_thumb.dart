import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../theme/studio_theme.dart';

/// Displays an authenticated thumbnail image using X-Token HTTP header (never query params).
class RemoteThumb extends StatelessWidget {
  const RemoteThumb({
    super.key,
    required this.api,
    required this.rawUrl,
    this.fallbackIcon = Icons.image_outlined,
    this.fit = BoxFit.cover,
  });

  final StudioApiClient api;
  final String rawUrl;
  final IconData fallbackIcon;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final uri = api.resolveMediaUri(rawUrl);
    if (uri == null) {
      return Container(
        color: StudioColors.surfaceHighest,
        alignment: Alignment.center,
        child: Icon(fallbackIcon, color: StudioColors.textMuted, size: 28),
      );
    }
    return Image.network(
      uri.toString(),
      headers: api.authHeaders(),
      fit: fit,
      errorBuilder: (_, __, ___) => Container(
        color: StudioColors.surfaceHighest,
        alignment: Alignment.center,
        child: Icon(fallbackIcon, color: StudioColors.textMuted, size: 28),
      ),
      loadingBuilder: (_, child, progress) {
        if (progress == null) return child;
        return Container(
          color: StudioColors.surfaceHighest,
          alignment: Alignment.center,
          child: const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.gold),
          ),
        );
      },
    );
  }
}
