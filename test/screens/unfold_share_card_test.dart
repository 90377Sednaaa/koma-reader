import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_m3_shapes.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_poster_spec.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

void main() {
  final palette = generateUnfoldPalette(123);
  final yearlyData = KomaUnfoldData(
    period: UnfoldPeriod.yearly(year: 2026),
    totalChapters: 1482,
    activeDays: 186,
    estimatedMinutes: 7440, // 124h
    longestStreak: 64,
    uniqueSeriesRead: 42,
    peakMonth: 'October',
    topGenres: const [
      TopGenreEntry(name: 'Seinen', chaptersRead: 820, seriesCount: 14),
    ],
    topTitle: const TopMangaEntry(
      key: 'k1',
      title: 'Chainsaw Man',
      coverUrl: '',
      sourceId: 'source_alpha',
      chaptersRead: 327,
    ),
    top5: const [
      TopMangaEntry(
        key: 'k1',
        title: 'Chainsaw Man',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 327,
      ),
      TopMangaEntry(
        key: 'k2',
        title: 'Jujutsu Kaisen',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 294,
      ),
      TopMangaEntry(
        key: 'k3',
        title: 'Dandadan',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 218,
      ),
      TopMangaEntry(
        key: 'k4',
        title: 'Sakamoto Days',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 176,
      ),
      TopMangaEntry(
        key: 'k5',
        title: 'Kagurabachi',
        coverUrl: '',
        sourceId: 'source_alpha',
        chaptersRead: 132,
      ),
    ],
    persona: const ReadingPersona(
      type: PersonaType.midnightBinger,
      title: 'The Midnight Binger',
      badgeGlyph: '🌙',
      tagline: 'Late night sessions',
      description: '72% of chapters read after 11 PM.',
    ),
    proceduralSeed: 999,
    milestones: [
      UnfoldMilestone(
        kind: UnfoldMilestoneKind.chapters,
        threshold: 1000,
        displayValue: '1K',
        label: 'Chapters Read',
        reachedAt: DateTime(2026, 8, 12),
        accentHex: 0xFF60A5FA,
        secondaryHex: 0xFF2563EB,
        tier: 4,
      ),
      UnfoldMilestone(
        kind: UnfoldMilestoneKind.minutes,
        threshold: 5000,
        displayValue: '5K',
        label: 'Minutes Read',
        reachedAt: DateTime(2026, 9, 4),
        accentHex: 0xFF34D399,
        secondaryHex: 0xFF059669,
        tier: 4,
      ),
      UnfoldMilestone(
        kind: UnfoldMilestoneKind.series,
        threshold: 50,
        displayValue: '50',
        label: 'Series Explored',
        reachedAt: DateTime(2026, 10, 2),
        accentHex: 0xFFFBBF24,
        secondaryHex: 0xFFD97706,
        tier: 3,
      ),
      UnfoldMilestone(
        kind: UnfoldMilestoneKind.streak,
        threshold: 60,
        displayValue: '60d',
        label: 'Day Streak',
        reachedAt: DateTime(2026, 11, 1),
        accentHex: 0xFFF472B6,
        secondaryHex: 0xFFDB2777,
        tier: 4,
      ),
    ],
  );

  group('UnfoldShareCard Redesigned Editorial Posters', () {
    testWidgets(
      'all 3 archetypes render cleanly at embedded 216x384 with 360x640 export canvas, Tankobon covers, and sculpted milestones',
      (tester) async {
        for (int remix = 0; remix < UnfoldPosterArchetype.values.length; remix++) {
          final exportKey = GlobalKey();
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 216,
                    height: 384,
                    child: UnfoldShareCard(
                      data: yearlyData,
                      palette: palette,
                      repaintKey: exportKey,
                      remixIndex: remix,
                    ),
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull, reason: 'remix $remix overflowed');
          expect(find.text('KOMA UNFOLD'), findsOneWidget);
          expect(find.text('2026'), findsWidgets);
          expect(find.text('Chainsaw Man'), findsOneWidget,
              reason: 'remix $remix must show #1 title once');
          expect(find.text('1,482'), findsOneWidget);
          expect(find.text('The Midnight Binger'), findsOneWidget);
          expect(find.text('🌙'), findsNothing,
              reason: 'redesigned poster omits raw emoji glyphs');
          expect(find.text('コマ'), findsNothing);
          expect(find.text('koma.app'), findsNothing);
          expect(find.byType(UnfoldTankobonFrame), findsWidgets);
          expect(find.byType(UnfoldMilestoneDial), findsWidgets);
          expect(find.byType(UnfoldM3ShapeFrame), findsNothing);
          expect(find.byType(UnfoldM3BackdropMotifs), findsNothing);
          expect(find.byType(FittedBox), findsAtLeastNWidgets(1));

          // RepaintBoundary wraps canonical 360x640 canvas inside FittedBox.
          expect(
            tester.getSize(find.byKey(exportKey)),
            const Size(360, 640),
            reason: 'remix $remix export canvas must stay 360x640',
          );
        }
      },
    );

    testWidgets(
      'all 3 archetypes handle sparse data (empty top5, 0 milestones, 0 streak) with zero overflow',
      (tester) async {
        final sparseData = KomaUnfoldData(
          period: UnfoldPeriod.yearly(year: 2026),
          totalChapters: 88,
          activeDays: 20,
          estimatedMinutes: 420,
          topTitle: const TopMangaEntry(
            key: 'k1',
            title: 'Frieren',
            coverUrl: '',
            sourceId: 'source_alpha',
            chaptersRead: 50,
          ),
          top5: const [],
          persona: const ReadingPersona(
            type: PersonaType.theConsistentReader,
            title: 'The Consistent Reader',
            badgeGlyph: '☕',
            tagline: 'A chapter a day',
            description: 'Steady and true.',
          ),
          proceduralSeed: 555,
        );

        for (int remix = 0; remix < UnfoldPosterArchetype.values.length; remix++) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 320,
                  height: 568,
                  child: UnfoldShareCard(
                    data: sparseData,
                    palette: generateUnfoldPalette(555),
                    remixIndex: remix,
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull, reason: 'sparse remix $remix threw');
          expect(find.text('Frieren'), findsOneWidget);
          expect(find.text('88'), findsOneWidget);
          expect(find.text('The Consistent Reader'), findsOneWidget);
          expect(find.byType(UnfoldMilestoneDial), findsNothing);
        }
      },
    );

    testWidgets(
      'all 3 archetypes handle Mythic 50K+ power-reader numbers and prismatic milestones cleanly',
      (tester) async {
        final mythicData = KomaUnfoldData(
          period: UnfoldPeriod.yearly(year: 2026),
          totalChapters: 52410,
          activeDays: 365,
          estimatedMinutes: 100800,
          longestStreak: 1095,
          uniqueSeriesRead: 612,
          peakMonth: 'August',
          topGenres: const [
            TopGenreEntry(name: 'Action', chaptersRead: 25000, seriesCount: 220),
          ],
          topTitle: yearlyData.topTitle,
          top5: yearlyData.top5,
          persona: const ReadingPersona(
            type: PersonaType.theSpeedrunner,
            title: 'The Speedrunner',
            badgeGlyph: '⚡',
            tagline: 'Unstoppable momentum',
            description: 'Fastest reader around.',
          ),
          proceduralSeed: 777,
          milestones: [
            UnfoldMilestone(
              kind: UnfoldMilestoneKind.chapters,
              threshold: 50000,
              displayValue: '50K',
              label: 'Chapters Read',
              reachedAt: DateTime(2026, 11, 10),
              accentHex: 0xFF67E8F9,
              secondaryHex: 0xFFC084FC,
              tier: 7,
            ),
            UnfoldMilestone(
              kind: UnfoldMilestoneKind.streak,
              threshold: 1095,
              displayValue: '3y',
              label: 'Day Streak',
              reachedAt: DateTime(2026, 11, 15),
              accentHex: 0xFF67E8F9,
              secondaryHex: 0xFFFDE047,
              tier: 7,
            ),
          ],
        );

        for (int remix = 0; remix < UnfoldPosterArchetype.values.length; remix++) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 360,
                  height: 640,
                  child: UnfoldShareCard(
                    data: mythicData,
                    palette: generateUnfoldPalette(777),
                    remixIndex: remix,
                  ),
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull, reason: 'mythic remix $remix threw');
          expect(find.text('52,410'), findsOneWidget);
          expect(find.text('50K'), findsOneWidget);
          expect(find.text('3y'), findsWidgets);
        }
      },
    );
  });

  group('UnfoldShareCard basic stats & milestones', () {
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

    testWidgets('UnfoldShareCard renders top title, stats and branding',
        (tester) async {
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

    testWidgets(
        'UnfoldShareCard displays unlocked milestone medallions when earned',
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
  });
}
