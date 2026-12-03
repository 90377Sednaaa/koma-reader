import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/home_source_switcher_pill.dart';

class _StubSource extends ChapterSource {
  _StubSource(this.id, this.name, {this.health = SourceHealth.healthy});

  @override
  final String id;
  @override
  final String name;
  @override
  final SourceHealth health;
  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'HomeSourceSwitcherPill shows the active source and switches it from '
      'the quick sheet', (tester) async {
    final wc = _StubSource('source_alpha', 'SourceAlpha');
    final md = _StubSource('source_beta', 'SourceBeta');
    final mk =
        _StubSource('source_gamma', 'SourceGamma', health: SourceHealth.cooldown);
    final catalog = CatalogProvider(chapterSources: [wc, md, mk]);
    await catalog.loadPrimarySource();

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: Center(child: HomeSourceSwitcherPill()),
          ),
        ),
      ),
    );

    expect(find.text('SourceAlpha'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('home_source_switcher_pill')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('home_source_switcher_pill')));
    await tester.pumpAndSettle();

    expect(find.text('KOMA ORIGINAL SOURCES'), findsOneWidget);
    expect(find.text('Switch source'), findsOneWidget);
    expect(find.text('SourceBeta'), findsOneWidget);
    expect(find.text('Cooling down'), findsOneWidget);
    expect(find.text('Ready'), findsNWidgets(2));

    await tester.tap(find.text('SourceBeta'));
    await tester.pumpAndSettle();

    expect(catalog.primarySourceId, 'source_beta');
    expect(find.text('SourceBeta'), findsOneWidget);
    expect(find.text('KOMA ORIGINAL SOURCES'), findsNothing);
  });

  testWidgets(
      'HomeSourceSwitcherPill lists Community Extensions directly in one unified sheet',
      (tester) async {
    final wc = _StubSource('source_alpha', 'SourceAlpha');
    final ext = MihonSourceAdapter(
      sourceId: '999',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asura.example',
    );
    final catalog = CatalogProvider(chapterSources: [wc]);
    await catalog.loadPrimarySource();
    await catalog.registerExtensionSources([ext]);

    await tester.pumpWidget(
      ChangeNotifierProvider<CatalogProvider>.value(
        value: catalog,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: Center(child: HomeSourceSwitcherPill()),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home_source_switcher_pill')));
    await tester.pumpAndSettle();

    expect(find.text('KOMA ORIGINAL SOURCES'), findsOneWidget);
    expect(find.text('COMMUNITY EXTENSIONS'), findsOneWidget);
    expect(find.text('Asura Scans'), findsOneWidget);

    await tester.tap(find.text('Asura Scans'));
    await tester.pumpAndSettle();

    expect(catalog.primarySourceId, 'mihon_999');
  });
}
