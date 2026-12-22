import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../services/koma_image_caches.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../widgets/koma_toast.dart';
import '../reader/manga_page_canvas.dart';
import '../reader/manga_page_controller.dart';
import '../reader/reader_page_exporter.dart';

/// Opens [CoverViewerScreen] with a smooth fade transition.
Future<void> showCoverViewer(
  BuildContext context, {
  required String coverUrl,
  required String title,
  Map<String, String>? headers,
}) {
  if (coverUrl.trim().isEmpty) return Future.value();
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black87,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => CoverViewerScreen(
        coverUrl: coverUrl,
        title: title,
        headers: headers ?? headersForCoverUrl(coverUrl),
      ),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        ),
        child: child,
      ),
    ),
  );
}

/// Full-screen zoomable cover viewer with Share and Save-to-Gallery actions.
class CoverViewerScreen extends StatefulWidget {
  const CoverViewerScreen({
    super.key,
    required this.coverUrl,
    required this.title,
    this.headers,
  });

  final String coverUrl;
  final String title;
  final Map<String, String>? headers;

  @override
  State<CoverViewerScreen> createState() => _CoverViewerScreenState();
}

class _CoverViewerScreenState extends State<CoverViewerScreen>
    with SingleTickerProviderStateMixin {
  final MangaPageController _controller = MangaPageController();
  AnimationController? _zoomAnim;
  Offset? _pendingDoubleTapPos;
  DateTime? _suppressTapUntil;
  bool _chromeVisible = true;
  bool _saving = false;
  bool _sharing = false;

  static const Duration _chromeDuration = Duration(milliseconds: 220);

  @override
  void dispose() {
    _zoomAnim?.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _toggleChrome() {
    final suppress = _suppressTapUntil;
    if (suppress != null && DateTime.now().isBefore(suppress)) {
      _suppressTapUntil = null;
      return;
    }
    setState(() => _chromeVisible = !_chromeVisible);
  }

  void _toggleZoom() {
    final focal =
        _pendingDoubleTapPos ?? MediaQuery.sizeOf(context).center(Offset.zero);
    _pendingDoubleTapPos = null;
    final size = MediaQuery.sizeOf(context);
    final startZoom = _controller.zoom;
    final startOffset = _controller.offset;
    final targetZoom = _controller.isZoomed ? 1.0 : 2.0;
    final targetOffset = targetZoom <= MangaPageController.zoomThreshold
        ? Offset.zero
        : MangaPageController.computeFocalOffset(
            focal: focal,
            fromZoom: startZoom,
            fromOffset: startOffset,
            toZoom: targetZoom,
            viewportSize: size,
            imageSize: _controller.imageSize,
          );

    _zoomAnim?.dispose();
    final anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _zoomAnim = anim;
    anim.addListener(() {
      if (!mounted) return;
      final t = Curves.easeOutCubic.transform(anim.value);
      _controller.setAnimatedTransform(
        zoom: ui.lerpDouble(startZoom, targetZoom, t)!,
        offset: Offset.lerp(startOffset, targetOffset, t)!,
        viewportSize: size,
      );
    });
    anim.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          targetZoom <= MangaPageController.zoomThreshold) {
        _controller.reset();
      }
    });
    anim.forward(from: 0.0);
  }

  Future<File> _prepareCoverFile() async {
    final cached = await KomaImageCaches.covers.getSingleFile(
      widget.coverUrl,
      headers: widget.headers,
    );
    final ext =
        await sniffedImageExtension(cached) ?? readerImageExtensionFor(widget.coverUrl);
    final tmpDir = await getTemporaryDirectory();
    var slug = widget.title
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '')
        .toLowerCase();
    if (slug.length > 40) slug = slug.substring(0, 40);
    final base = 'koma-cover-${slug.isEmpty ? 'image' : slug}';
    final out = File('${tmpDir.path}/$base$ext');
    return cached.copy(out.path);
  }

  Future<void> _downloadCover() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final granted = await Gal.requestPermission(toAlbum: true);
      if (!granted) {
        if (mounted) {
          showKomaToast(
            context,
            message: 'Gallery permission is required to save covers.',
            icon: Icons.lock_outline_rounded,
          );
        }
        return;
      }
      final file = await _prepareCoverFile();
      await Gal.putImage(file.path, album: 'Koma');
      unawaited(HapticFeedback.mediumImpact());
      if (mounted) {
        showKomaToast(
          context,
          message: 'Cover saved to Koma album',
          icon: Icons.check_circle_outline_rounded,
        );
      }
    } catch (_) {
      if (mounted) {
        showKomaToast(
          context,
          message: 'Could not save cover image',
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _shareCover() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final file = await _prepareCoverFile();
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: widget.title,
        ),
      );
    } catch (_) {
      if (mounted) {
        showKomaToast(
          context,
          message: 'Could not share cover image',
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('cover_viewer_gesture'),
              behavior: HitTestBehavior.translucent,
              onTap: _toggleChrome,
              onDoubleTapDown: (d) => _pendingDoubleTapPos = d.globalPosition,
              onDoubleTap: _toggleZoom,
              child: MangaPageCanvas(
                imageProvider: CachedNetworkImageProvider(
                  widget.coverUrl,
                  headers: widget.headers,
                  cacheManager: KomaImageCaches.covers,
                ),
                controller: _controller,
                backgroundColor: Colors.black,
                onDoubleTapDragStarted: () {
                  _zoomAnim?.stop();
                  _suppressTapUntil =
                      DateTime.now().add(const Duration(milliseconds: 500));
                },
                loadingBuilder: (_, _) => Center(
                  child: KomaMorphingLoader(size: 38, color: colors.primary),
                ),
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
          // Top bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedSlide(
                duration: _chromeDuration,
                curve: Curves.easeOutCubic,
                offset: _chromeVisible ? Offset.zero : const Offset(0, -0.2),
                child: AnimatedOpacity(
                  duration: _chromeDuration,
                  curve: Curves.easeInOutCubic,
                  opacity: _chromeVisible ? 1 : 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Row(
                        children: [
                          _GlassIconButton(
                            key: const ValueKey('cover_viewer_close'),
                            icon: Icons.close_rounded,
                            tooltip: 'Close',
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.bodyStrong.copyWith(
                                color: Colors.white,
                                shadows: const [
                                  Shadow(blurRadius: 8, color: Colors.black87),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Bottom action pill (Share & Download)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedSlide(
                duration: _chromeDuration,
                curve: Curves.easeOutCubic,
                offset: _chromeVisible ? Offset.zero : const Offset(0, 0.2),
                child: AnimatedOpacity(
                  duration: _chromeDuration,
                  curve: Curves.easeInOutCubic,
                  opacity: _chromeVisible ? 1 : 0,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 24),
                      child: Center(
                        child: RepaintBoundary(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(28),
                            child: BackdropFilter(
                              filter:
                                  ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(28),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _CoverActionButton(
                                      key: const ValueKey('cover_viewer_share'),
                                      icon: Icons.share_rounded,
                                      label: 'Share',
                                      busy: _sharing,
                                      onTap: _shareCover,
                                    ),
                                    Container(
                                      width: 1,
                                      height: 20,
                                      margin: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                      color:
                                          Colors.white.withValues(alpha: 0.14),
                                    ),
                                    _CoverActionButton(
                                      key: const ValueKey(
                                          'cover_viewer_download'),
                                      icon: Icons.download_rounded,
                                      label: 'Save',
                                      busy: _saving,
                                      onTap: _downloadCover,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  const _GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Material(
          color: Colors.black.withValues(alpha: 0.56),
          shape: CircleBorder(
            side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: IconButton(
            icon: Icon(icon, color: Colors.white, size: 22),
            tooltip: tooltip,
            onPressed: onPressed,
          ),
        ),
      ),
    );
  }
}

class _CoverActionButton extends StatelessWidget {
  const _CoverActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const KomaCircularProgressIndicator(
                  size: 18,
                  strokeWidth: 2,
                  color: Colors.white,
                )
              else
                Icon(icon, color: Colors.white, size: 19),
              const SizedBox(width: 8),
              Text(
                label,
                style: context.komaText.bodySmallStrong.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
