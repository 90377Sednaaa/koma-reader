import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/download_service.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/chapter_download_indicator.dart';

void main() {
  Widget wrap(Widget child) {
    return MaterialApp(
      theme: AppTheme.pureDark,
      home: Scaffold(body: Center(child: child)),
    );
  }

  testWidgets('idle state shows downward arrow inside circular outline',
      (tester) async {
    await tester.pumpWidget(
      wrap(const ChapterDownloadIndicator(status: DownloadTaskStatus.none)),
    );

    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets(
      'transitions seamlessly from queued wiggly -> active determinate -> downloaded check',
      (tester) async {
    var status = DownloadTaskStatus.queued;
    DownloadProgress? progress;
    late StateSetter setHostState;

    await tester.pumpWidget(
      wrap(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return ChapterDownloadIndicator(
              status: status,
              progress: progress,
            );
          },
        ),
      ),
    );

    // Queued: wiggly spinner around downward arrow.
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));

    // Active with determinate progress: flattens to smooth spinner around arrow.
    setHostState(() {
      status = DownloadTaskStatus.active;
      progress = const DownloadProgress(done: 3, total: 10);
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    // Downloaded: seamlessly morphs into filled circle with checkmark.
    setHostState(() {
      status = DownloadTaskStatus.downloaded;
      progress = null;
    });
    await tester.pump();
    // Mid-transition both icons cross-morph.
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    // Completed: only checkmark remains.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNothing);
  });

  testWidgets('failed state shows error outline icon', (tester) async {
    await tester.pumpWidget(
      wrap(const ChapterDownloadIndicator(status: DownloadTaskStatus.failed)),
    );

    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
  });
}
