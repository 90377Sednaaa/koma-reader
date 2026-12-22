import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/widgets/pressable.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final haptics = <String>[];

  setUp(() {
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        haptics.add(call.arguments as String? ?? '');
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> pumpButton(
    WidgetTester tester, {
    required bool hapticsEnabled,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressableScale(
              haptics: hapticsEnabled,
              onTap: () {},
              child: const SizedBox(width: 80, height: 40),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a press ticks exactly once', (tester) async {
    await pumpButton(tester, hapticsEnabled: true);

    await tester.tap(find.byType(PressableScale));
    await tester.pumpAndSettle();

    expect(
      haptics,
      ['HapticFeedbackType.selectionClick'],
      reason: 'one method-channel roundtrip per tap, never two',
    );
  });

  testWidgets('haptics: false leaves the feedback to the action',
      (tester) async {
    await pumpButton(tester, hapticsEnabled: false);

    await tester.tap(find.byType(PressableScale));
    await tester.pumpAndSettle();

    expect(haptics, isEmpty,
        reason: 'the caller reports its own heavier impact');
  });
}
