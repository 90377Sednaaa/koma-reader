import 'package:material_ui/material_ui.dart';

import '../../services/koma_expressions.dart';

/// Unboxed reader initial loader displaying one of Koma's loading
/// expressions at random on solid pure black.
///
/// The artwork is intentionally static - no breathing, scale, or opacity
/// animation is applied. Set `Koma expressions` off in Appearance to render
/// just the black canvas.
class ReaderMangaLoader extends StatefulWidget {
  const ReaderMangaLoader({
    super.key,
    this.size = 150,
    this.backgroundColor = Colors.black,
  });

  final double size;
  final Color backgroundColor;

  @override
  State<ReaderMangaLoader> createState() => _ReaderMangaLoaderState();
}

class _ReaderMangaLoaderState extends State<ReaderMangaLoader> {
  late final String _asset = KomaExpressions.randomLoadingAsset();

  @override
  Widget build(BuildContext context) {
    final showExpressions = KomaExpressions.enabled(context);
    return ColoredBox(
      color: widget.backgroundColor,
      child: Center(
        child: showExpressions
            ? Image.asset(
                _asset,
                key: const Key('reader_loading_expression'),
                width: widget.size,
                height: widget.size,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}
