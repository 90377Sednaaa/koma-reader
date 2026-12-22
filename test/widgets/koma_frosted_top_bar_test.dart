import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/glass.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Widget buildHarness({required bool scrolled}) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: KomaFrostedTopBar(
                scrolled: scrolled,
                child: const SizedBox(
                  height: 54,
                  child: Center(child: Text('Header')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('mounts zero BackdropFilter at rest', (tester) async {
    await tester.pumpWidget(buildHarness(scrolled: false));
    await tester.pumpAndSettle();

    expect(find.text('Header'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsNothing,
    );
  });

  testWidgets('mounts BackdropFilter when scrolled', (tester) async {
    await tester.pumpWidget(buildHarness(scrolled: true));
    await tester.pumpAndSettle();

    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsOneWidget,
    );
  });

  testWidgets('removes BackdropFilter when scrolled returns to false',
      (tester) async {
    await tester.pumpWidget(buildHarness(scrolled: true));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.pumpWidget(buildHarness(scrolled: false));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsNothing,
    );
  });
}
