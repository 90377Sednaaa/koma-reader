import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/widgets/glass/koma_glass_dialog.dart';
import 'package:koma/theme/app_theme.dart';

void main() {
  testWidgets('confirmDeleteDownloads invokes KomaGlassDialog instead of AlertDialog', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => confirmDeleteDownloads(context, 3),
              child: const Text('Delete'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.byType(KomaGlassDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Delete 3 downloads?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(KomaGlassDialog), findsNothing);
  });
}
