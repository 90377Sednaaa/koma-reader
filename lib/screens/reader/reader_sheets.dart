part of 'reader_screen.dart';

extension _ReaderSheets on ReaderScreenState {
  /// Saves the displayed page into the 'Koma' gallery album. The cached
  /// file is copied to a temp file with a real image extension first: the
  /// cache manager stores pages as `<uuid>.file`, MediaStore rejects
  /// unknown extensions on Android 11+ (octet-stream cannot enter the
  /// Images collection), and gallery apps cannot index them anywhere.
  Future<void> _savePageToGallery(int page, File cached) async {
    final dir = await getTemporaryDirectory();
    final ext =
        await sniffedImageExtension(cached) ?? readerImageExtensionFor(_pages[page]);
    final tmp = File('${dir.path}/${readerPageFileBase(_title, page)}$ext');
    try {
      await cached.copy(tmp.path);
      await Gal.putImage(tmp.path, album: 'Koma');
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {
        // best effort - never mask the save result
      }
    }
  }

  /// Mihon-style page sheet: every action fetches the page image through
  /// the page cache manager (a downloaded chapter serves it from disk,
  /// otherwise it downloads and caches like any reader page).
  ///
  /// A page the source uploaded as several stacked chunks is joined back
  /// into one image file first, so what lands in the gallery is the whole
  /// page and not just its head chunk.
  Future<File> _resolveChunkFile(String url, BaseCacheManager manager) async {
    if (manager is DownloadAwareCacheManager) {
      final local = await manager.localFileForUrlAsync(url);
      if (local != null) return local;
    }
    final mihonSourceId = _nativeMihonSourceId;
    if (mihonSourceId != null &&
        canUseNativeMihonImageFetch(mihonSourceId, url)) {
      final path = await MihonExtensionService.instance.fetchImageToFile(
        sourceId: mihonSourceId,
        url: url,
        pool: 'reader',
      );
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (await file.exists()) return file;
      }
    }
    return manager.getSingleFile(url, headers: _source.imageHeaders);
  }

  Future<File?> _pageImageFile(int page) async {
    final chunks = _chunksOf(page);
    if (chunks.isEmpty) return null;
    final manager = _pageManager ?? KomaImageCaches.readerPages;
    try {
      if (chunks.length == 1) {
        return await _resolveChunkFile(chunks.first, manager);
      }
      return await _stackedPageFile(chunks, manager, page);
    } catch (_) {
      return null;
    }
  }

  /// Joins the chunks of one page into a single PNG file.
  Future<File?> _stackedPageFile(
    List<String> chunks,
    BaseCacheManager manager,
    int page,
  ) async {
    final images = <ui.Image>[];
    try {
      for (final chunk in chunks) {
        final file = await _resolveChunkFile(chunk, manager);
        final bytes = await file.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        images.add(frame.image);
      }
      final merged = await stackImages(images);
      final data = await merged.toByteData(format: ui.ImageByteFormat.png);
      merged.dispose();
      if (data == null) return null;
      final dir = await getTemporaryDirectory();
      final out = File('${dir.path}/${readerPageFileBase(_title, page)}.stacked.png');
      await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return out;
    } finally {
      for (final image in images) {
        image.dispose();
      }
    }
  }

  void _showPageActions(int page) {
    HapticFeedback.mediumImpact();
    showKomaGlassSheet<void>(
      context: context,
      title: 'Page ${page + 1} of ${_pages.length}',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: const Icon(Icons.copy_rounded, size: 20),
            iconColor: sheetContext.komaColors.textMuted,
            title: Text(
              'Copy to clipboard',
              style: sheetContext.komaText.body.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              'Paste the image into any chat or note.',
              style: sheetContext.komaText.meta,
            ),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              final file = await _pageImageFile(page);
              if (!mounted) return;
              if (file == null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Could not fetch the page image.')));
                return;
              }
              try {
                // Native path: the file lands on the clipboard as image
                // content via the app's FileProvider (Android 13+ shows
                // it in the clipboard editor for direct pasting). The
                // explicit mime keeps the paste preview image-typed even
                // when the cached file lost its extension.
                await const MethodChannel('koma/clipboard')
                    .invokeMethod('copyImage', {
                  'path': file.path,
                  'mime': readerImageMimeFor(_pages[page]),
                });
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Image copied to clipboard')));
              } on PlatformException catch (_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text(
                        'Could not copy the image on this device.')));
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.save_alt_rounded, size: 20),
            iconColor: sheetContext.komaColors.textMuted,
            title: Text(
              'Save page',
              style: sheetContext.komaText.body.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            onTap: () async {
              Navigator.of(sheetContext).pop();
              final file = await _pageImageFile(page);
              if (!mounted) return;
              if (file == null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Could not fetch the page image.')));
                return;
              }
              try {
                // gal's putImage requests access internally but ignores
                // the answer - gate on it here so a denied grant never
                // reaches MediaStore as a confusing failure.
                final granted = await Gal.requestPermission(toAlbum: true);
                if (!mounted) return;
                if (!granted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'Gallery access is off - allow it in Settings.')));
                  return;
                }
                await _savePageToGallery(page, file);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Saved to your gallery')));
              } on GalException catch (e) {
                if (!mounted) return;
                final message = switch (e.type) {
                  GalExceptionType.permissionDenied =>
                    'Gallery access is off - allow it in Settings.',
                  GalExceptionType.notEnoughSpace =>
                    'Storage is full - could not save the page.',
                  GalExceptionType.notSupportedFormat =>
                    'This page format can not be saved.',
                  GalExceptionType.unexpected => 'Could not save the page.',
                };
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(message)));
              } catch (_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Could not save the page.')));
              }
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Resolves the URL for the WebView escape hatch. Falls back to the
  /// source baseUrl for Mihon community extensions so Cloudflare solves always work.
  String? _resolveSeriesUrl(SourceEntry? entry) {
    if (entry != null) {
      final sUrl = _source.seriesUrl(entry);
      if (sUrl != null && sUrl.isNotEmpty) return sUrl;
    }
    final source = _source;
    if (source is MihonSourceAdapter && source.baseUrl.isNotEmpty) {
      return source.baseUrl;
    }
    return null;
  }

  /// Non-null when the active source can build a real series page.
  VoidCallback? get _seriesPageOpener {
    if (_resolveSeriesUrl(widget.entry) == null) return null;
    return _openSeriesPage;
  }

  /// Whether a catcher-routed body element's rendered bounds contain
  /// [global] (the element itself can never receive the tap directly).

  Future<void> _openSeriesPage() async {
    final url = _resolveSeriesUrl(widget.entry);
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return;

    final service = MihonExtensionService.instance;
    final adapter = _source is MihonSourceAdapter ? _source : null;
    // A community extension's OkHttp requests carry the extension's own UA.
    // cf_clearance is bound to UA + IP, so the solve has to spoof that exact
    // UA or the retried request is challenged again.
    final userAgent = await adapter?.resolvedUserAgent();

    // Headless first: mint cf_clearance in the hidden WebView and resume the
    // reader in place when it works. The visible WebView below stays as the
    // fallback for interactive Turnstile / hCaptcha challenges.
    final solved = await service.solveCloudflare(
      url,
      userAgent: userAgent,
      sourceId: adapter?.sourceId,
    );
    if (solved.solved) {
      await service.flushCookies();
      if (adapter != null) {
        await adapter.refreshImageHeadersAfterSolve(url);
      }
      if (!mounted) return;
      _retryAfterCloudflareSolve();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cloudflare challenge cleared')),
      );
      return;
    }

    // What the jar held before the user browsed: only a CHANGED value means a
    // real clearance was minted (a page visit alone must not count).
    final previous = clearanceFromCookieHeader(
      await service.getCookieHeader(url),
    );

    if (!mounted) return;
    final navigator = Navigator.of(context);
    await navigator.push(MaterialPageRoute<void>(
      builder: (_) => SeriesWebViewScreen(
        title: _title,
        url: uri,
        userAgent: userAgent,
      ),
    ));
    if (!mounted) return;
    final finalized = await service.finalizeWebViewSolve(
      url,
      previousClearance: previous,
      userAgent: userAgent,
    );
    if (!finalized) return;
    await service.flushCookies();
    if (adapter != null) {
      await adapter.refreshImageHeadersAfterSolve(url);
    }
    if (!mounted) return;
    _retryAfterCloudflareSolve();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Cloudflare challenge cleared')),
    );
  }

  /// Re-runs whichever reader load the Cloudflare banner was blocking.
  void _retryAfterCloudflareSolve() {
    if (_error != null) {
      _loadChapters();
    } else if (_pageError != null || _pages.isEmpty) {
      _openChapter(_chapterIndex);
    } else {
      for (final p in _pageErrors.toList()) {
        _retryPage(p);
      }
    }
  }

  void _showChapterSheet() {
    final chapters = _chapters ?? const <Chapter>[];
    // Read state comes from the same row the reader saves progress into, so a
    // chapter that was finished earlier in the session (or in a previous one)
    // is already marked. The local tier covers titles that were never saved
    // to the library, which is the common case for a source-only read.
    final completed = context
            .read<BookmarkProvider>()
            .progressFor(_bookmarkKey)
            ?.completedChapterIds ??
        const <String>[];
    showKomaGlassSheet<void>(
      context: context,
      title: 'Chapters (${chapters.length})',
      builder: (sheetContext) => _ChapterSheetList(
        chapters: chapters,
        currentIndex: _chapterIndex,
        completedChapterIds: completed.toSet(),
        onSelect: (index) {
          Navigator.of(sheetContext).pop();
          _openChapter(index);
        },
      ),
    );
  }
}
