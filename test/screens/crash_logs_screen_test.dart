import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/screens/profile/crash_logs_screen.dart';
import 'package:koma/services/crash_log_service.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CrashLogService.instance.init();
    await CrashLogService.instance.clear();
  });

  testWidgets('CrashLogsScreen shows empty state when no crashes exist', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const CrashLogsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Crash & Error Logs'), findsOneWidget);
    expect(find.text('No crashes recorded'), findsOneWidget);
    final checkIcon = tester.widget<Icon>(
      find.byIcon(Icons.check_circle_outline_rounded),
    );
    expect(checkIcon.color, AppTheme.pureDarkPalette.textMuted);
  });

  testWidgets('CrashLogsScreen displays captured errors and expands stack trace', (tester) async {
    CrashLogService.instance.recordError(
      Exception('HTTP 500 Internal Server Error'),
      StackTrace.fromString('Fake stack trace line 1\nFake stack trace line 2'),
      tag: 'MihonExtension',
      context: 'MangaFire discover',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const CrashLogsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('MihonExtension'), findsOneWidget);
    expect(find.text('MangaFire discover'), findsOneWidget);
    expect(find.textContaining('HTTP 500 Internal Server Error'), findsOneWidget);

    // Stack trace is collapsed initially
    expect(find.text('STACK TRACE'), findsNothing);

    // Tap to expand
    await tester.tap(find.text('MihonExtension'));
    await tester.pumpAndSettle();

    expect(find.text('STACK TRACE'), findsOneWidget);
    expect(find.textContaining('Fake stack trace line 1'), findsOneWidget);
  });

  testWidgets('CrashLogsScreen clear button wipes logs after confirmation', (tester) async {
    CrashLogService.instance.recordError('Fatal crash', null, tag: 'NativeHost');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const CrashLogsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('NativeHost'), findsOneWidget);

    // Tap delete icon in top bar
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Clear crash logs?'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('No crashes recorded'), findsOneWidget);
    expect(CrashLogService.instance.logs, isEmpty);
  });
}
