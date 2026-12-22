import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/theme/app_theme.dart';

import 'unfold_archive_screen.dart';

/// Row model displayed on [UnfoldSeriesListScreen].
class UnfoldSeriesListItem {
  const UnfoldSeriesListItem({
    required this.key,
    required this.sourceId,
    required this.title,
    required this.coverUrl,
    required this.subtitle,
  });

  final String key;
  final String sourceId;
  final String title;
  final String coverUrl;
  final String subtitle;
}

/// Full-screen ranked list page for Unfold's "Top Manga" and "Newly Started"
/// sections, modeled on the Replay Top Artists page with rounded-rect manga covers.
class UnfoldSeriesListScreen extends StatelessWidget {
  const UnfoldSeriesListScreen({
    super.key,
    required this.title,
    required this.periodSubtitle,
    required this.items,
    required this.bookmarks,
    this.onShare,
  });

  final String title;
  final String periodSubtitle;
  final List<UnfoldSeriesListItem> items;
  final Map<String, Bookmark> bookmarks;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(height: topInset + 60),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: colors.textPrimary,
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          height: 1.12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        periodSubtitle,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: colors.textMuted,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return InkWell(
                    onTap: () => openUnfoldSeriesDetail(
                      context,
                      seriesKey: item.key,
                      title: item.title,
                      coverUrl: item.coverUrl,
                      sourceId: item.sourceId,
                      bookmarks: bookmarks,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 74,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: context.komaHairline(
                                  isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : Colors.black.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: UnfoldCoverArt(
                              url: item.coverUrl,
                              borderRadius: 8,
                              iconSize: 20,
                            ),
                          ),
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 28,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                color: colors.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    color: colors.textPrimary,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    height: 1.25,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  item.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.textMuted,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              SliverToBoxAdapter(
                child: SizedBox(height: bottomInset + 28),
              ),
            ],
          ),
          Positioned(
            top: topInset + 8,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                UnfoldFloatingCircleAction(
                  tooltip: 'Back',
                  icon: Icons.arrow_back_rounded,
                  colors: colors,
                  isDark: isDark,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                if (onShare != null)
                  UnfoldFloatingCircleAction(
                    tooltip: 'Share recap',
                    icon: Icons.share_rounded,
                    colors: colors,
                    isDark: isDark,
                    onTap: onShare!,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
