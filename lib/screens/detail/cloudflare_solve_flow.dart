import 'package:material_ui/material_ui.dart';

import '../../services/mihon/cloudflare_clearance.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import 'series_webview_screen.dart';

/// Clears a community extension's Cloudflare challenge, with the visible
/// WebView as the fallback.
///
/// Headless first: the hidden solver spoofs the extension's own User-Agent
/// (a clearance is bound to UA + IP) and, when it succeeds, the retried
/// OkHttp/Dart image requests carry the fresh cookie. A managed challenge that
/// asks for a human aborts quickly and opens [SeriesWebViewScreen] with the
/// same UA; when the user finishes the check, the new clearance and its UA are
/// recorded so later requests stop being challenged.
///
/// Returns true when a NEW clearance is available. Callers then re-run their
/// load.
Future<bool> solveCloudflareForSource(
  BuildContext context,
  MihonSourceAdapter source, {
  String? url,
  String? title,
}) async {
  final service = MihonExtensionService.instance;
  final target = (url != null && url.trim().isNotEmpty) ? url : source.baseUrl;
  final targetUri = Uri.tryParse(target);
  if (target.isEmpty || targetUri == null || !targetUri.hasScheme) return false;

  final userAgent = await source.resolvedUserAgent();
  final headless = await service.solveCloudflare(
    target,
    userAgent: userAgent,
    sourceId: source.sourceId,
  );
  if (headless.solved) {
    await service.flushCookies();
    await source.refreshImageHeadersAfterSolve(target);
    return true;
  }

  // Only a CHANGED value counts: merely viewing the page must not be
  // mistaken for a solve.
  final previous = clearanceFromCookieHeader(
    await service.getCookieHeader(target),
  );
  if (!context.mounted) return false;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SeriesWebViewScreen(
        title: title ?? source.name,
        url: targetUri,
        userAgent: userAgent,
      ),
    ),
  );
  if (!context.mounted) return false;

  final cleared = await service.finalizeWebViewSolve(
    target,
    previousClearance: previous,
    userAgent: userAgent,
  );
  if (!cleared) return false;
  await service.flushCookies();
  await source.refreshImageHeadersAfterSolve(target);
  return true;
}
