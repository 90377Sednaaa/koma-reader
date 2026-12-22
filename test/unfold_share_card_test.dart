import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

void main() {
  final sampleData = KomaUnfoldData(
    period: UnfoldPeriod.yearly(year: 2026),
    totalChapters: 88,
    activeDays: 20,
    estimatedMinutes: 420,
    longestStreak: 14,
    uniqueSeriesRead: 2,
    topTitle: const TopMangaEntry(
      key: 'k1',
      title: 'Frieren',
      coverUrl: '',
      sourceId: 'source_alpha',
      chaptersRead: 50,
    ),
    top5: const [
      TopMangaEntry(
        key: 'k1',
        title: 'Frieren',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 50,
      ),
      TopMangaEntry(
        key: 'k2',
        title: 'Chainsaw Man',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 38,
      ),
    ],
    persona: const ReadingPersona(
      type: PersonaType.theConsistentReader,
      title: 'The Consistent Reader',
      badgeGlyph: '☕',
      tagline: 'A chapter a day',
      description: 'Steady and true.',
    ),
    peakDay: DateTime(2026, 10, 15),
    peakDayChapters: 10,
    proceduralSeed: 555,
  );

  testWidgets('UnfoldShareCard renders top title, stats and branding', (tester) async {
    final palette = generateUnfoldPalette(sampleData.proceduralSeed);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldShareCard(data: sampleData, palette: palette),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Frieren'), findsOneWidget);
    expect(find.textContaining('88'), findsOneWidget);
    expect(find.text('The Consistent Reader'), findsOneWidget);
    expect(find.textContaining('KOMA UNFOLD'), findsOneWidget);
  });

  testWidgets('UnfoldShareCard displays unlocked milestone medallions when earned',
      (tester) async {
    final palette = generateUnfoldPalette(sampleData.proceduralSeed);
    final dataWithMilestone = KomaUnfoldData(
      period: UnfoldPeriod.yearly(year: 2026),
      totalChapters: 120,
      activeDays: 20,
      estimatedMinutes: 600,
      longestStreak: 14,
      uniqueSeriesRead: 3,
      topTitle: sampleData.topTitle,
      top5: sampleData.top5,
      persona: sampleData.persona,
      proceduralSeed: 555,
      milestones: [
        UnfoldMilestone(
          kind: UnfoldMilestoneKind.chapters,
          threshold: 100,
          displayValue: '100',
          label: 'Chapters Read',
          reachedAt: DateTime(2026, 6, 1),
          accentHex: 0xFF60A5FA,
          secondaryHex: 0xFF2563EB,
          tier: 1,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfoldShareCard(data: dataWithMilestone, palette: palette),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(UnfoldMilestoneDial), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
  });
}
