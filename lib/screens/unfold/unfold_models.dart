enum UnfoldType { monthly, yearly }

class UnfoldPeriod {
  const UnfoldPeriod._({
    required this.type,
    required this.year,
    this.month,
    required this.start,
    required this.end,
    required this.title,
    required this.shortTitle,
  });

  factory UnfoldPeriod.monthly({required int year, required int month}) {
    final start = DateTime(year, month, 1);
    final end = (month == 12)
        ? DateTime(year + 1, 1, 1)
        : DateTime(year, month + 1, 1);
    final monthNames = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ];
    final shortMonthNames = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];

    final monthName = monthNames[month - 1];
    final shortMonth = shortMonthNames[month - 1];

    return UnfoldPeriod._(
      type: UnfoldType.monthly,
      year: year,
      month: month,
      start: start,
      end: end,
      title: '$monthName $year',
      shortTitle: '$shortMonth $year',
    );
  }

  factory UnfoldPeriod.yearly({required int year}) {
    final start = DateTime(year, 1, 1);
    final end = DateTime(year + 1, 1, 1);
    return UnfoldPeriod._(
      type: UnfoldType.yearly,
      year: year,
      month: null,
      start: start,
      end: end,
      title: '$year Year in Manga',
      shortTitle: '$year',
    );
  }

  final UnfoldType type;
  final int year;
  final int? month;
  final DateTime start;
  final DateTime end;
  final String title;
  final String shortTitle;

  bool get isMonthly => type == UnfoldType.monthly;
  bool get isYearly => type == UnfoldType.yearly;
  String get label => title;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnfoldPeriod &&
          runtimeType == other.runtimeType &&
          type == other.type &&
          year == other.year &&
          month == other.month;

  @override
  int get hashCode => Object.hash(type, year, month);
}

class TopMangaEntry {
  const TopMangaEntry({
    required this.key,
    required this.title,
    required this.coverUrl,
    required this.sourceId,
    required this.chaptersRead,
  });

  final String key;
  final String title;
  final String coverUrl;
  final String sourceId;
  final int chaptersRead;
}

class TopGenreEntry {
  const TopGenreEntry({
    required this.name,
    required this.chaptersRead,
    required this.seriesCount,
  });

  final String name;
  final int chaptersRead;
  final int seriesCount;
}

enum PersonaType {
  midnightBinger,
  theDevotee,
  theExplorer,
  theSpeedrunner,
  theConsistentReader,
}

class ReadingPersona {
  const ReadingPersona({
    required this.type,
    required this.title,
    required this.badgeGlyph,
    required this.tagline,
    required this.description,
  });

  final PersonaType type;
  final String title;
  final String badgeGlyph;
  final String tagline;
  final String description;
}

class NewMangaEntry {
  const NewMangaEntry({
    required this.key,
    required this.title,
    required this.coverUrl,
    required this.sourceId,
    required this.startedAt,
  });

  final String key;
  final String title;
  final String coverUrl;
  final String sourceId;
  final DateTime startedAt;
}

enum UnfoldMilestoneKind { chapters, minutes, series, streak }

class UnfoldMilestone {
  const UnfoldMilestone({
    required this.kind,
    required this.threshold,
    required this.displayValue,
    required this.label,
    required this.reachedAt,
    required this.accentHex,
    required this.secondaryHex,
    this.tier = 0,
    this.unlocked = true,
    this.currentProgress = 0,
  });

  final UnfoldMilestoneKind kind;
  final int threshold;
  final String displayValue;
  final String label;
  final DateTime reachedAt;
  final int accentHex;
  final int secondaryHex;

  /// 0-based progression tier within this milestone category (drives per-tier
  /// metallic colors from violet -> sapphire -> cyan -> teal -> emerald-gold -> solar).
  final int tier;

  /// Whether the milestone has been reached in the target year.
  final bool unlocked;

  /// Current cumulative progress toward [threshold] (useful for locked items).
  final int currentProgress;

  /// Short category label for compact 3-column milestone grids.
  String get shortLabel => switch (kind) {
        UnfoldMilestoneKind.chapters => 'Chapters',
        UnfoldMilestoneKind.minutes => 'Minutes',
        UnfoldMilestoneKind.series => 'Series',
        UnfoldMilestoneKind.streak => 'Streak',
      };

  /// Whether this milestone sits at the top Mythic Prismatic Diamond tier.
  bool get isPrismatic => tier >= 7;

  /// Human-readable full headline combining the exact threshold and label
  /// (e.g. `50,000 Chapters Read`, `10-Year Streak`, `30 Day Streak`).
  String get fullHeadline {
    if (kind == UnfoldMilestoneKind.streak) {
      if (threshold >= 365 && threshold % 365 == 0) {
        final years = threshold ~/ 365;
        return '$years-Year Streak';
      }
      return '$threshold Day Streak';
    }
    return '${_formatFullThreshold(threshold)} $label';
  }

  static String _formatFullThreshold(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}

class KomaUnfoldData {
  const KomaUnfoldData({
    required this.period,
    required this.totalChapters,
    required this.activeDays,
    required this.estimatedMinutes,
    required this.topTitle,
    required this.top5,
    this.topSeries = const [],
    required this.persona,
    this.peakDay,
    this.peakDayChapters = 0,
    required this.proceduralSeed,
    this.newlyStarted = const [],
    this.longestStreak = 0,
    this.uniqueSeriesRead = 0,
    this.favoriteWeekday,
    this.peakReadingWindow,
    this.peakMonth,
    this.peakMonthChapters = 0,
    this.topGenres = const [],
    this.milestones = const [],
  });

  final UnfoldPeriod period;
  final int totalChapters;
  final int activeDays;
  final int estimatedMinutes;
  final TopMangaEntry topTitle;
  final List<TopMangaEntry> top5;
  final List<TopMangaEntry> topSeries;
  final ReadingPersona persona;
  final DateTime? peakDay;
  final int peakDayChapters;
  final int proceduralSeed;
  final List<NewMangaEntry> newlyStarted;
  final int longestStreak;
  final int uniqueSeriesRead;
  final String? favoriteWeekday;
  final String? peakReadingWindow;
  final String? peakMonth;
  final int peakMonthChapters;
  final List<TopGenreEntry> topGenres;
  final List<UnfoldMilestone> milestones;

  bool get hasNewDiscoveries => newlyStarted.isNotEmpty;
}
