import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/koma_glass_sheet.dart';

void main() {
  group('KomaGlassSheet', () {
    testWidgets(
      'renders 24dp radius, single handle, title, subtitle, trailing, footer, and zero BoxShadow',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: KomaGlassSheet(
                title: 'Filters',
                subtitle: 'Filter the browse feeds',
                trailingAction: const Text('Clear all'),
                footer: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Apply'),
                ),
                child: const SizedBox(height: 80, child: Text('Body')),
              ),
            ),
          ),
        );

        expect(find.byKey(const ValueKey('koma_sheet_handle')), findsOneWidget);
        expect(find.text('Filters'), findsOneWidget);
        expect(find.text('Filter the browse feeds'), findsOneWidget);
        expect(find.text('Clear all'), findsOneWidget);
        expect(find.text('Body'), findsOneWidget);
        expect(find.text('Apply'), findsOneWidget);

        final containers = tester.widgetList<Container>(
          find.descendant(
            of: find.byType(KomaGlassSheet),
            matching: find.byType(Container),
          ),
        );
        final outer = containers.first;
        final decoration = outer.decoration! as BoxDecoration;
        expect(
          decoration.borderRadius,
          const BorderRadius.vertical(top: Radius.circular(24)),
        );
        expect(decoration.boxShadow, isNull);
      },
    );

    testWidgets('supports custom handleKey', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Scaffold(
            body: KomaGlassSheet(
              handleKey: ValueKey('category_sheet_handle'),
              child: Text('Body'),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('category_sheet_handle')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('koma_sheet_handle')), findsNothing);
    });

    testWidgets(
      'avoidKeyboard lifts footer above simulated keyboard viewInsets',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showKomaSheetModal<void>(
                      context: context,
                      builder: (_) => const KomaGlassSheet(
                        title: 'Categories',
                        avoidKeyboard: true,
                        footer: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Apply'),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: TextField(),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        tester.view.viewInsets = const FakeViewPadding(
          bottom: 500,
          left: 0,
          top: 0,
          right: 0,
        );
        await tester.pumpAndSettle();

        final applyBottom = tester.getBottomRight(find.text('Apply')).dy;
        expect(applyBottom, lessThan(900));
      },
    );

    testWidgets(
      'showKomaSheetModal fills full viewport width with zero right-edge gap on phone viewports',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showKomaSheetModal<void>(
                      context: context,
                      builder: (_) => const KomaGlassSheet(
                        title: 'Narrow Content',
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: SizedBox(width: 120, child: Text('Short')),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();

        final sheetSize = tester.getSize(find.byType(KomaGlassSheet));
        expect(sheetSize.width, 412);
      },
    );
  });

  group('whenSheetTransitionSettled', () {
    testWidgets(
      'waits for modal sheet entrance animation before firing',
      (tester) async {
        var settledCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showKomaSheetModal<void>(
                      context: context,
                      builder: (_) => _TransitionProbe(
                        onSettled: () => settledCount++,
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(settledCount, 0);

        await tester.pump(const Duration(milliseconds: 400));
        expect(settledCount, 1);
      },
    );

    testWidgets(
      'fires immediately post-frame on an already-settled route',
      (tester) async {
        var settledCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: _TransitionProbe(
                onSettled: () => settledCount++,
              ),
            ),
          ),
        );

        await tester.pump();
        expect(settledCount, 1);
      },
    );

    testWidgets(
      'does not fire if cancelled before entrance transition completes',
      (tester) async {
        var settledCount = 0;
        VoidCallback? cancel;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showKomaSheetModal<void>(
                      context: context,
                      builder: (_) => _TransitionProbe(
                        onRegistered: (c) => cancel = c,
                        onSettled: () => settledCount++,
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(settledCount, 0);

        cancel?.call();
        await tester.pump(const Duration(milliseconds: 300));
        expect(settledCount, 0);
      },
    );
  });
}

class _TransitionProbe extends StatefulWidget {
  const _TransitionProbe({
    required this.onSettled,
    this.onRegistered,
  });

  final VoidCallback onSettled;
  final ValueChanged<VoidCallback>? onRegistered;

  @override
  State<_TransitionProbe> createState() => _TransitionProbeState();
}

class _TransitionProbeState extends State<_TransitionProbe> {
  VoidCallback? _cancel;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    _cancel = whenSheetTransitionSettled(context, widget.onSettled);
    widget.onRegistered?.call(_cancel!);
  }

  @override
  void dispose() {
    _cancel?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const KomaGlassSheet(
      child: SizedBox(height: 80, child: Text('Probe')),
    );
  }
}
