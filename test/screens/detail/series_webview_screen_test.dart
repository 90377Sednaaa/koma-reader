import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/detail/series_webview_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

class _FakeWebViewPlatform extends WebViewPlatform {
  _FakeWebViewPlatform(this.controllerState);

  final _FakeControllerState controllerState;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) =>
      _FakeWebViewController(params, controllerState);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) =>
      _FakeNavigationDelegate(params, controllerState);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _FakeWebViewWidget(params);
}

class _FakeControllerState {
  bool canGoBackValue = false;
  String? currentUrlValue;
  int goBackCalls = 0;
  int reloadCalls = 0;
  PageEventCallback? onPageFinished;
  UrlChangeCallback? onUrlChange;
  ProgressCallback? onProgress;
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params, this.state) : super.implementation();

  final _FakeControllerState state;

  @override
  Future<void> setOnProgress(ProgressCallback onProgress) async {
    state.onProgress = onProgress;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {
    state.onPageFinished = onPageFinished;
  }

  @override
  Future<void> setOnUrlChange(UrlChangeCallback onUrlChange) async {
    state.onUrlChange = onUrlChange;
  }

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params, this.state) : super.implementation();

  final _FakeControllerState state;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> setUserAgent(String? userAgent) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    state.currentUrlValue ??= params.uri.toString();
  }

  @override
  Future<bool> canGoBack() async => state.canGoBackValue;

  @override
  Future<void> goBack() async {
    state.goBackCalls++;
  }

  @override
  Future<void> reload() async {
    state.reloadCalls++;
  }

  @override
  Future<String?> currentUrl() async => state.currentUrlValue;
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  late _FakeControllerState state;

  setUp(() {
    state = _FakeControllerState();
    WebViewPlatform.instance = _FakeWebViewPlatform(state);
  });

  Future<void> pushWebView(
    WidgetTester tester, {
    Uri? url,
    Future<bool> Function(Uri)? launchExternalUrl,
  }) async {
    final target = url ?? Uri.parse('https://example.com/series/one-piece');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SeriesWebViewScreen(
                        title: 'One Piece',
                        url: target,
                        launchExternalUrl: launchExternalUrl,
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('system back navigates WebView history before exiting', (
    tester,
  ) async {
    state.canGoBackValue = true;
    await pushWebView(tester);

    expect(find.byType(SeriesWebViewScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(state.goBackCalls, 1);
    expect(find.byType(SeriesWebViewScreen), findsOneWidget);

    // Once at the first page, system back exits the WebView.
    state.canGoBackValue = false;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(SeriesWebViewScreen), findsNothing);
  });

  testWidgets('Close button exits immediately even when history exists', (
    tester,
  ) async {
    state.canGoBackValue = true;
    await pushWebView(tester);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(state.goBackCalls, 0);
    expect(find.byType(SeriesWebViewScreen), findsNothing);
  });

  testWidgets('Open in browser launches the current navigated URL', (
    tester,
  ) async {
    Uri? launched;
    await pushWebView(
      tester,
      launchExternalUrl: (uri) async {
        launched = uri;
        return true;
      },
    );

    state.currentUrlValue = 'https://example.com/chapter/42';
    await tester.tap(find.byKey(const ValueKey('webview_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in browser'));
    await tester.pumpAndSettle();

    expect(launched, Uri.parse('https://example.com/chapter/42'));
  });

  testWidgets('Open in browser falls back to initial URL and reports failure', (
    tester,
  ) async {
    Uri? launched;
    await pushWebView(
      tester,
      launchExternalUrl: (uri) async {
        launched = uri;
        return false;
      },
    );

    state.currentUrlValue = 'about:blank';
    await tester.tap(find.byKey(const ValueKey('webview_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in browser'));
    await tester.pumpAndSettle();

    expect(launched, Uri.parse('https://example.com/series/one-piece'));
    expect(find.text('Could not open in browser.'), findsOneWidget);
  });

  testWidgets('Reload menu item triggers controller reload', (tester) async {
    await pushWebView(tester);

    await tester.tap(find.byKey(const ValueKey('webview_overflow_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reload'));
    await tester.pumpAndSettle();

    expect(state.reloadCalls, 1);
  });

  testWidgets('tapping header displays full URL sheet', (tester) async {
    await pushWebView(
      tester,
      url: Uri.parse('https://mangafire.to/manga/one-piece-12345'),
    );

    await tester.tap(find.byKey(const ValueKey('webview_url_header')));
    await tester.pumpAndSettle();

    expect(
      find.text('https://mangafire.to/manga/one-piece-12345'),
      findsOneWidget,
    );
    expect(find.text('Copy URL'), findsOneWidget);
  });
}
