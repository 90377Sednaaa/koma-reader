import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/home_updates_pill.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(body: Center(child: child)),
      );

  testWidgets('stays hidden and non-interactive when bell is in view or unreadCount is 0',
      (tester) async {
    var tapped = false;

    await tester.pumpWidget(wrap(
      HomeUpdatesPill(
        bellOutOfView: false,
        unreadCount: 3,
        onTap: () => tapped = true,
      ),
    ));

    final opacity = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(HomeUpdatesPill),
        matching: find.byType(Opacity),
      ).first,
    );
    expect(opacity.opacity, 0.0);
    final ignore = tester.widget<IgnorePointer>(
      find.descendant(
        of: find.byType(HomeUpdatesPill),
        matching: find.byType(IgnorePointer),
      ).first,
    );
    expect(ignore.ignoring, isTrue);

    await tester.pumpWidget(wrap(
      HomeUpdatesPill(
        bellOutOfView: true,
        unreadCount: 0,
        onTap: () => tapped = true,
      ),
    ));
    await tester.pumpAndSettle();

    final opacityZero = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(HomeUpdatesPill),
        matching: find.byType(Opacity),
      ).first,
    );
    expect(opacityZero.opacity, 0.0);
    expect(tapped, isFalse);
  });

  testWidgets('slides in with singular/plural count and triggers onTap when visible',
      (tester) async {
    var tapped = false;

    await tester.pumpWidget(wrap(
      HomeUpdatesPill(
        bellOutOfView: true,
        unreadCount: 1,
        onTap: () => tapped = true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('1 New Update'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);

    await tester.pumpWidget(wrap(
      HomeUpdatesPill(
        bellOutOfView: true,
        unreadCount: 5,
        onTap: () => tapped = true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('5 New Updates'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home_updates_pill')));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });

  testWidgets('caps label at 99+ New Updates', (tester) async {
    await tester.pumpWidget(wrap(
      HomeUpdatesPill(
        bellOutOfView: true,
        unreadCount: 142,
        onTap: () {},
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('99+ New Updates'), findsOneWidget);
  });
}
