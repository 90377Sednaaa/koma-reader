import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import '../services/mihon/mihon_extension_model.dart';
import '../services/mihon/mihon_extension_service.dart';
import '../theme/app_theme.dart';

/// Renders the icon for a chapter source (`LocalSource` or an installed
/// community extension icon).
class SourceLogo extends StatelessWidget {
  const SourceLogo({
    super.key,
    required this.sourceId,
    this.size = 18,
    this.borderRadius = 4,
    this.fit = BoxFit.contain,
  });

  final String sourceId;
  final double size;
  final double borderRadius;
  final BoxFit fit;

  /// Returns a bundled asset path for [sourceId], or `null` when none exists.
  static String? assetForSource(String sourceId) => null;

  MihonExtension? _findExtensionFor(String extId) {
    final service = MihonExtensionService.instance;
    for (final ext in service.installed) {
      if (ext.sources.any((s) => s.id == extId)) return ext;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (sourceId == 'local') {
      final colors = context.komaColors;
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surfaceHigh,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        child: Icon(
          Icons.folder_outlined,
          size: size * 0.65,
          color: colors.textMuted,
        ),
      );
    }

    if (sourceId.startsWith('mihon_')) {
      final extId = sourceId.replaceFirst('mihon_', '');
      return ListenableBuilder(
        listenable: MihonExtensionService.instance,
        builder: (context, _) {
          final ext = _findExtensionFor(extId);
          if (ext != null) {
            if (ext.iconBytes != null && ext.iconBytes!.isNotEmpty) {
              final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
              final cachePx = (size * pixelRatio).round();
              return RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  child: Image.memory(
                    ext.iconBytes!,
                    width: size,
                    height: size,
                    cacheWidth: cachePx > 0 ? cachePx : null,
                    fit: fit,
                    errorBuilder: (_, _, _) => _buildFallback(context),
                  ),
                ),
              );
            }
            if (ext.defaultIconUrl.isNotEmpty) {
              return RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  child: CachedNetworkImage(
                    imageUrl: ext.defaultIconUrl,
                    width: size,
                    height: size,
                    fit: fit,
                    placeholder: (_, _) => _buildFallback(context),
                    errorWidget: (_, _, _) => _buildFallback(context),
                  ),
                ),
              );
            }
          }
          return _buildFallback(context);
        },
      );
    }

    return _buildFallback(context);
  }

  Widget _buildFallback(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(
        Icons.public_rounded,
        size: size * 0.65,
        color: colors.textMuted,
      ),
    );
  }
}
