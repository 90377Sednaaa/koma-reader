import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/reader_mode.dart';
import 'package:koma/widgets/reader_mode_icon.dart';

/// Reproduces the reading-mode sheet's exact composition: a modal bottom
/// sheet whose ListTiles use [ReaderModeIcon] as `leading`. A regression
/// here throws "BoxConstraints has NaN values" and takes the whole sheet
/// layout down with "Leading widget consumes the entire tile width".
Future<void> _openModeSheet(WidgetTester tester, {double textScale = 1.0}) async {
  await tester.pumpWidget(MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
    child: MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (sheetContext) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final mode in ReaderMode.values)
                      ListTile(
                        leading: ReaderModeIcon(
                          mode: mode,
                          size: 21,
                          color: Colors.white,
                        ),
                        title: Text(mode.name),
                        onTap: () => Navigator.of(sheetContext).pop(),
                      ),
                  ],
                ),
              ),
            ),
            child: const Text('open sheet'),
          ),
        ),
      ),
    ),
    ),
  ));
  await tester.tap(find.text('open sheet'));
  await tester.pumpAndSettle();
}
void main() {
  testWidgets('mode sheet ListTiles lay out without exceptions',
      (tester) async {
    await _openModeSheet(tester);

    expect(find.text('ltr'), findsOneWidget);
    expect(tester.takeException(), isNull,
        reason: 'no NaN constraints / tile-layout assertions may fire');
  });

  testWidgets('mode sheet survives phone surface + enlarged system text',
      (tester) async {
    // Phone-like surface and a large accessibility text scale - the real
    // device differs from the default test surface in exactly these.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await _openModeSheet(tester, textScale: 1.3);

    expect(find.text('ltr'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mode sheet lays out on the smallest plausible phone',
      (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await _openModeSheet(tester);

    expect(find.text('ltr'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the icon composes cleanly inside a plain ListTile',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: ListTile(
            leading: ReaderModeIcon(
                mode: ReaderMode.vertical, size: 21, color: Colors.white),
            title: const Text('Vertical scroll'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
