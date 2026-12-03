/// Pure genre-seed selection for library-driven recommendations.
library;

/// Picks the most common genres across the reader's library.
///
/// Tallies every genre name across [genreLists], orders by hit count
/// descending (ties break alphabetically ascending) and keeps at most
/// [count] names. Empty input or no usable names yields an empty list.
List<String> topGenres(Iterable<List<String>> genreLists, {int count = 3}) {
  if (count <= 0) return const [];
  final tally = <String, int>{};
  for (final genres in genreLists) {
    for (final genre in genres) {
      final name = genre.trim();
      if (name.isEmpty) continue;
      tally[name] = (tally[name] ?? 0) + 1;
    }
  }
  final names = tally.keys.toList()
    ..sort((a, b) {
      final byCount = tally[b]!.compareTo(tally[a]!);
      if (byCount != 0) return byCount;
      return a.compareTo(b);
    });
  return names.take(count).toList();
}
