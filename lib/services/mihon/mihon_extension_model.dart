import 'dart:typed_data';

final RegExp _tachiyomiPrefixRe = RegExp(
  r'^tachiyomi\s*:\s*',
  caseSensitive: false,
);

/// Removes the legacy `"Tachiyomi: "` prefix embedded in extension APK labels
/// and repository manifests so Koma displays clean source names.
String stripExtensionNamePrefix(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final stripped = trimmed.replaceFirst(_tachiyomiPrefixRe, '').trim();
  return stripped.isEmpty ? trimmed : stripped;
}

/// Display metadata for a configured Mihon extension repository, parsed from
/// `repo.json` or the repository index and persisted locally so the
/// Extension Repositories sheet can show the repository's real name and logo.
class MihonRepoMetadata {
  const MihonRepoMetadata({
    this.name,
    this.shortName,
    this.website,
    this.iconUrl,
  });

  factory MihonRepoMetadata.fromJson(Map<String, dynamic> json) {
    String? clean(Object? v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    return MihonRepoMetadata(
      name: clean(json['name']),
      shortName: clean(json['shortName']),
      website: clean(json['website']),
      iconUrl: clean(json['iconUrl'] ?? json['icon'] ?? json['logo'] ?? json['avatar']),
    );
  }

  final String? name;
  final String? shortName;
  final String? website;
  final String? iconUrl;

  /// Best human-readable repository name (`name` -> `shortName`), or `null`.
  String? get displayName {
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    final s = shortName?.trim();
    if (s != null && s.isNotEmpty) return s;
    return null;
  }

  /// Concise provider name for extension attribution (`shortName` -> `name`),
  /// e.g. `'Keiyoushi'`.
  String? get providerName {
    final s = shortName?.trim();
    if (s != null && s.isNotEmpty) return s;
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    return null;
  }

  /// Derives a readable extension provider name from a repository, APK, or
  /// icon URL (e.g. `raw.githubusercontent.com/keiyoushi/...` -> `'Keiyoushi'`).
  static String? deriveProviderNameFromUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final trimmed = rawUrl.trim();
    final owner = _extractGithubOwner(trimmed);
    if (owner != null && owner.isNotEmpty) {
      if (owner == owner.toLowerCase()) {
        return owner[0].toUpperCase() + owner.substring(1);
      }
      return owner;
    }
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host ?? '';
    if (host.isNotEmpty) {
      return host.replaceFirst(RegExp(r'^www\.', caseSensitive: false), '');
    }
    return null;
  }

  bool get isEmpty =>
      displayName == null &&
      (website == null || website!.trim().isEmpty) &&
      (iconUrl == null || iconUrl!.trim().isEmpty);

  MihonRepoMetadata mergeWith(MihonRepoMetadata other) => MihonRepoMetadata(
        name: other.name ?? name,
        shortName: other.shortName ?? shortName,
        website: other.website ?? website,
        iconUrl: other.iconUrl ?? iconUrl,
      );

  Map<String, dynamic> toJson() => {
        if (name != null) 'name': name,
        if (shortName != null) 'shortName': shortName,
        if (website != null) 'website': website,
        if (iconUrl != null) 'iconUrl': iconUrl,
      };

  /// Resolves a repository logo URL for [repoUrl]:
  /// 1. Explicit `iconUrl` from `repo.json` (absolute or resolved against repo base).
  /// 2. GitHub owner avatar (`https://github.com/<owner>.png?size=96`) for
  ///    `raw.githubusercontent.com`, `github.com`, and `<owner>.github.io` repos.
  /// 3. Origin favicon (`https://<host>/favicon.ico`) for website or custom hosts.
  static String? resolveIconUrl(String repoUrl, {MihonRepoMetadata? meta}) {
    final explicit = meta?.iconUrl?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      final parsed = Uri.tryParse(explicit);
      if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
        return explicit;
      }
      final base = Uri.tryParse(repoUrl.trim());
      if (base != null && base.hasScheme && base.host.isNotEmpty) {
        return base.resolve(explicit).toString();
      }
    }

    final githubOwner = _extractGithubOwner(repoUrl) ??
        (meta?.website != null ? _extractGithubOwner(meta!.website!) : null);
    if (githubOwner != null) {
      return 'https://github.com/$githubOwner.png?size=96';
    }

    final websiteUri =
        meta?.website != null ? Uri.tryParse(meta!.website!.trim()) : null;
    if (websiteUri != null &&
        (websiteUri.scheme == 'https' || websiteUri.scheme == 'http') &&
        websiteUri.host.isNotEmpty) {
      return '${websiteUri.scheme}://${websiteUri.host}/favicon.ico';
    }

    final repoUri = Uri.tryParse(repoUrl.trim());
    if (repoUri != null &&
        (repoUri.scheme == 'https' || repoUri.scheme == 'http') &&
        repoUri.host.isNotEmpty) {
      return '${repoUri.scheme}://${repoUri.host}/favicon.ico';
    }
    return null;
  }

  static String? _extractGithubOwner(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase();
    if (host == 'raw.githubusercontent.com' ||
        host == 'github.com' ||
        host == 'www.github.com') {
      final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (seg.isNotEmpty) return seg.first;
    }
    if (host.endsWith('.github.io')) {
      final owner = host.substring(0, host.length - '.github.io'.length);
      if (owner.isNotEmpty && !owner.contains('.')) return owner;
    }
    return null;
  }
}

/// Metadata for a single manga source contained within a Mihon extension.
class MihonSourceInfo {
  const MihonSourceInfo({
    required this.id,
    required this.name,
    this.lang = '',
    this.baseUrl = '',
  });

  factory MihonSourceInfo.fromJson(Map<String, dynamic> json) {
    return MihonSourceInfo(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      lang: json['lang']?.toString() ?? '',
      baseUrl: json['baseUrl']?.toString() ?? '',
    );
  }

  final String id;
  final String name;
  final String lang;
  final String baseUrl;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'lang': lang,
    'baseUrl': baseUrl,
  };
}

/// Metadata describing a compiled Mihon/Tachiyomi extension package.
class MihonExtension {
  const MihonExtension({
    required this.pkg,
    required this.name,
    required this.versionName,
    required this.versionCode,
    this.apk,
    this.lang = 'en',
    this.isNsfw = false,
    this.nsfw = 0,
    this.sources = const [],
    this.apkSize,
    this.iconBytes,
    this.iconUrl,
    this.companionUrl,
    this.repoName,
    this.isInstalled = false,
    this.hasUpdate = false,
    this.extensionLib = '',
    this.sourcesError,
  });

  factory MihonExtension.fromJson(Map<String, dynamic> json) {
    final rawSources = json['sources'];
    final sourcesList = <MihonSourceInfo>[];
    if (rawSources is List) {
      for (final s in rawSources) {
        if (s is Map) {
          sourcesList.add(MihonSourceInfo.fromJson(Map<String, dynamic>.from(s)));
        }
      }
    }

    final nsfwRaw = json['nsfw'];
    final int nsfwVal = nsfwRaw is num
        ? nsfwRaw.toInt()
        : (nsfwRaw == true ? 3 : 1);
    final isNsfw = nsfwVal == 3 || nsfwRaw == true;

    final rawCode = json['code'] ?? json['versionCode'];
    final versionCode = rawCode is num
        ? rawCode.toInt()
        : int.tryParse(rawCode?.toString() ?? '') ?? 0;

    final rawIcon = json['icon'];
    Uint8List? iconBytes;
    if (rawIcon is Uint8List) {
      iconBytes = rawIcon;
    } else if (rawIcon is List<int>) {
      iconBytes = Uint8List.fromList(rawIcon);
    }

    return MihonExtension(
      pkg: json['pkg']?.toString() ?? '',
      name: stripExtensionNamePrefix(json['name']?.toString() ?? ''),
      versionName: json['version']?.toString() ?? json['versionName']?.toString() ?? '',
      versionCode: versionCode,
      apk: json['apk']?.toString(),
      lang: json['lang']?.toString() ?? 'en',
      isNsfw: isNsfw,
      nsfw: nsfwVal,
      sources: sourcesList,
      apkSize: (json['apkSize'] as num?)?.toInt(),
      iconBytes: iconBytes,
      iconUrl: json['iconUrl']?.toString(),
      companionUrl: json['companionUrl']?.toString(),
      repoName: _readError(json['repoName']),
      isInstalled: json['isInstalled'] == true,
      hasUpdate: json['hasUpdate'] == true,
      extensionLib: json['extensionLib']?.toString() ?? '',
      sourcesError: _readError(json['sourcesError']),
    );
  }

  /// Native load failures arrive as strings; anything blank means "no error".
  static String? _readError(Object? raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    return text.isEmpty ? null : text;
  }

  final String pkg;
  final String name;
  final String versionName;

  /// Extension display name with any legacy `"Tachiyomi: "` prefix stripped.
  String get displayName => stripExtensionNamePrefix(name);
  final int versionCode;
  final String? apk;
  final String lang;
  final bool isNsfw;
  final int nsfw;
  final List<MihonSourceInfo> sources;
  final int? apkSize;
  final Uint8List? iconBytes;
  final String? iconUrl;

  /// Companion `.jar` asset (extension repo asset field 501). Present on every
  /// live extension even though this app loads the APK only; recorded so a
  /// future bundle-only extension can be detected instead of 404-ing.
  final String? companionUrl;

  /// Human-readable repository display name (for example from `repo.json` or
  /// a Mihon v2 JSON index), when known.
  final String? repoName;

  final bool isInstalled;
  final bool hasUpdate;

  /// `tachiyomix.extensionLib` declared by the APK manifest (`'1.6'` today).
  /// Empty for packages that do not declare it.
  final String extensionLib;

  /// Why the native host could not instantiate any source from this package,
  /// or `null` when loading succeeded. Drives the failure badge in the UI so a
  /// dead extension never looks healthy.
  final String? sourcesError;

  /// True when this package declares the 1.6 suspend source-api.
  bool get isApi16 => extensionLib.startsWith('1.6');

  bool get hasLoadFailure => sourcesError != null;

  bool get isMixed => nsfw == 2;

  /// NSFW rating as the repository enum: 1 = safe, 2 = mixed, 3 = adult.
  ///
  /// [nsfw] is 0 when the value was never supplied (a package constructed in
  /// Dart rather than parsed from an index). Serializing that as a boolean
  /// used to collapse 2/3 to 1/0, so a persisted mixed or adult entry came
  /// back as safe. Fall back to [isNsfw] instead of downgrading.
  int get nsfwRating =>
      nsfw == 1 || nsfw == 2 || nsfw == 3 ? nsfw : (isNsfw ? 3 : 1);

  String get defaultIconUrl => iconUrl?.trim() ?? '';

  /// Display attribution for the repository that hosts this extension.
  String get repoLabel {
    final named = repoName?.trim();
    if (named != null && named.isNotEmpty) return named;

    final derived = MihonRepoMetadata.deriveProviderNameFromUrl(apk ?? iconUrl);
    if (derived != null && derived.isNotEmpty) return derived;

    return 'Local extension';
  }

  MihonExtension copyWith({
    String? pkg,
    String? name,
    String? versionName,
    int? versionCode,
    String? apk,
    String? lang,
    bool? isNsfw,
    int? nsfw,
    List<MihonSourceInfo>? sources,
    int? apkSize,
    Uint8List? iconBytes,
    String? iconUrl,
    String? companionUrl,
    String? repoName,
    bool? isInstalled,
    bool? hasUpdate,
    String? extensionLib,
    String? sourcesError,
  }) {
    return MihonExtension(
      pkg: pkg ?? this.pkg,
      name: name ?? this.name,
      versionName: versionName ?? this.versionName,
      versionCode: versionCode ?? this.versionCode,
      apk: apk ?? this.apk,
      lang: lang ?? this.lang,
      isNsfw: isNsfw ?? this.isNsfw,
      nsfw: nsfw ?? this.nsfw,
      sources: sources ?? this.sources,
      apkSize: apkSize ?? this.apkSize,
      iconBytes: iconBytes ?? this.iconBytes,
      iconUrl: iconUrl ?? this.iconUrl,
      companionUrl: companionUrl ?? this.companionUrl,
      repoName: repoName ?? this.repoName,
      isInstalled: isInstalled ?? this.isInstalled,
      hasUpdate: hasUpdate ?? this.hasUpdate,
      extensionLib: extensionLib ?? this.extensionLib,
      // A successful re-load must be able to CLEAR a previous failure, so
      // callers pass an explicit `''` to reset rather than null.
      sourcesError: sourcesError == null
          ? this.sourcesError
          : _readError(sourcesError),
    );
  }

  Map<String, dynamic> toJson() => {
    'pkg': pkg,
    'name': name,
    'version': versionName,
    'code': versionCode,
    'apk': apk,
    'lang': lang,
    'nsfw': nsfwRating,
    'sources': sources.map((s) => s.toJson()).toList(),
    'apkSize': apkSize,
    'iconUrl': iconUrl,
    'companionUrl': companionUrl,
    'repoName': repoName,
    'isInstalled': isInstalled,
    'hasUpdate': hasUpdate,
    'extensionLib': extensionLib,
    'sourcesError': sourcesError,
  };
}

/// Dynamic filter models mapped 1-to-1 to Tachiyomi's `Filter<T>` hierarchy.
abstract class MihonFilter {
  const MihonFilter(this.name, {this.index});

  final String name;
  final int? index;

  static MihonFilter fromJson(Map<String, dynamic> json) {
    final type = json['type']?.toString().toLowerCase() ?? '';
    final name = json['name']?.toString() ?? '';
    final index = (json['index'] as num?)?.toInt();

    switch (type) {
      case 'header':
        return MihonFilterHeader(name, index: index);
      case 'separator':
        return MihonFilterSeparator(name, index: index);
      case 'select':
        final values = (json['values'] as List?)?.map((v) => v.toString()).toList() ?? [];
        final state = (json['state'] as num?)?.toInt() ?? 0;
        return MihonFilterSelect(name, values: values, state: state, index: index);
      case 'text':
        return MihonFilterText(name, state: json['state']?.toString() ?? '', index: index);
      case 'checkbox':
        return MihonFilterCheckBox(name, state: json['state'] == true, index: index);
      case 'tristate':
        return MihonFilterTriState(name, state: (json['state'] as num?)?.toInt() ?? 0, index: index);
      case 'group':
        final rawItems = json['items'] as List? ?? [];
        final items = <MihonFilter>[];
        for (final item in rawItems) {
          if (item is Map) {
            items.add(MihonFilter.fromJson(Map<String, dynamic>.from(item)));
          }
        }
        return MihonFilterGroup(name, items: items, index: index);
      case 'sort':
        final values = (json['values'] as List?)?.map((v) => v.toString()).toList() ?? [];
        final rawState = json['state'];
        int selectedIndex = 0;
        bool ascending = true;
        if (rawState is Map) {
          selectedIndex = (rawState['index'] as num?)?.toInt() ?? 0;
          ascending = rawState['ascending'] != false;
        }
        return MihonFilterSort(
          name,
          values: values,
          selectedIndex: selectedIndex,
          ascending: ascending,
          index: index,
        );
      default:
        return MihonFilterHeader(name, index: index);
    }
  }

  /// Deep copy through the wire format - the idiom every editor uses so a
  /// Source's cached `FilterList` is never mutated in place.
  static List<MihonFilter> cloneAll(List<MihonFilter> filters) =>
      [for (final filter in filters) MihonFilter.fromJson(filter.toJson())];

  /// Builds a working copy of [defaults] with the values of [applied] layered
  /// on top, so reopening a filter sheet shows what the reader actually set
  /// instead of snapping back to the source's untouched defaults.
  ///
  /// Unknown or half-parsed [applied] entries are skipped: an older saved
  /// payload must never crash the sheet.
  static List<MihonFilter> withApplied({
    required List<MihonFilter> defaults,
    List<Map<String, dynamic>> applied = const [],
  }) {
    final working = cloneAll(defaults);
    if (applied.isEmpty) return working;
    _mergeList(working, applied);
    return working;
  }

  static void _mergeList(List<MihonFilter> filters, List<Map<String, dynamic>> applied) {
    for (var i = 0; i < filters.length; i++) {
      final match = _appliedFor(filters[i], applied, i);
      if (match != null) _mergeState(filters[i], match);
    }
  }

  static Map<String, dynamic>? _appliedFor(
    MihonFilter filter,
    List<Map<String, dynamic>> applied,
    int index,
  ) {
    if (index < applied.length && _mergeShapeMatches(filter, applied[index])) {
      return applied[index];
    }
    for (final candidate in applied) {
      if (_mergeShapeMatches(filter, candidate)) return candidate;
    }
    return null;
  }

  static bool _mergeShapeMatches(MihonFilter filter, Map<String, dynamic> raw) =>
      raw['name']?.toString() == filter.name &&
      (raw['type']?.toString().toLowerCase() ?? '') == _typeNameOf(filter);

  static String _typeNameOf(MihonFilter filter) {
    if (filter is MihonFilterHeader) return 'header';
    if (filter is MihonFilterSeparator) return 'separator';
    if (filter is MihonFilterSelect) return 'select';
    if (filter is MihonFilterText) return 'text';
    if (filter is MihonFilterCheckBox) return 'checkbox';
    if (filter is MihonFilterTriState) return 'tristate';
    if (filter is MihonFilterGroup) return 'group';
    if (filter is MihonFilterSort) return 'sort';
    return '';
  }

  static void _mergeState(MihonFilter filter, Map<String, dynamic> raw) {
    final state = raw['state'];
    if (filter is MihonFilterSelect) {
      if (state is num && filter.values.isNotEmpty) {
        filter.state = state.toInt().clamp(0, filter.values.length - 1);
      }
    } else if (filter is MihonFilterText) {
      if (state != null) filter.state = state.toString();
    } else if (filter is MihonFilterCheckBox) {
      if (state is bool) filter.state = state;
    } else if (filter is MihonFilterTriState) {
      if (state is num) filter.state = state.toInt().clamp(0, 2);
    } else if (filter is MihonFilterSort) {
      if (state is Map) {
        final index = state['index'];
        if (index is num && filter.values.isNotEmpty) {
          filter.selectedIndex = index.toInt().clamp(0, filter.values.length - 1);
        }
        final ascending = state['ascending'];
        if (ascending is bool) filter.ascending = ascending;
      }
    } else if (filter is MihonFilterGroup) {
      final items = raw['items'];
      if (items is! List) return;
      final maps = <Map<String, dynamic>>[
        for (final item in items)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      _mergeList(filter.items, maps);
    }
  }

  Map<String, dynamic> toJson();
}


class MihonFilterHeader extends MihonFilter {
  const MihonFilterHeader(super.name, {super.index});

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'header',
    'name': name,
  };
}

class MihonFilterSeparator extends MihonFilter {
  const MihonFilterSeparator(super.name, {super.index});

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'separator',
    'name': name,
  };
}

class MihonFilterSelect extends MihonFilter {
  MihonFilterSelect(super.name, {required this.values, this.state = 0, super.index});

  final List<String> values;
  int state;

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'select',
    'name': name,
    'values': values,
    'state': state,
  };
}

class MihonFilterText extends MihonFilter {
  MihonFilterText(super.name, {this.state = '', super.index});

  String state;

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'text',
    'name': name,
    'state': state,
  };
}

class MihonFilterCheckBox extends MihonFilter {
  MihonFilterCheckBox(super.name, {this.state = false, super.index});

  bool state;

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'checkbox',
    'name': name,
    'state': state,
  };
}

/// TriState filter: 0 = ignore, 1 = include (+), 2 = exclude (-)
class MihonFilterTriState extends MihonFilter {
  MihonFilterTriState(super.name, {this.state = 0, super.index});

  int state;

  bool get isIgnored => state == 0;
  bool get isIncluded => state == 1;
  bool get isExcluded => state == 2;

  void cycle() {
    state = (state + 1) % 3;
  }

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'tristate',
    'name': name,
    'state': state,
  };
}

class MihonFilterGroup extends MihonFilter {
  MihonFilterGroup(super.name, {required this.items, super.index});

  final List<MihonFilter> items;

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'group',
    'name': name,
    'items': items.map((i) => i.toJson()).toList(),
  };
}

class MihonFilterSort extends MihonFilter {
  MihonFilterSort(
    super.name, {
    required this.values,
    this.selectedIndex = 0,
    this.ascending = true,
    super.index,
  });

  final List<String> values;
  int selectedIndex;
  bool ascending;

  @override
  Map<String, dynamic> toJson() => {
    if (index != null) 'index': index,
    'type': 'sort',
    'name': name,
    'values': values,
    'state': {'index': selectedIndex, 'ascending': ascending},
  };
}

// ---------------------------------------------------------------------------
// Filter activity
//
// The native host serializes EVERY filter of `getFilterList()`, untouched ones
// included, so "the serialized list is non-empty" can never mean "a filter is
// set". Activity is a per-filter comparison against the source's own pristine
// default state, which is why [defaults] matters: a source may default its
// Sort to descending, or pre-check a CheckBox.

/// How many filters in [current] hold a value that differs from [defaults].
///
/// Pure and total: malformed entries are skipped instead of throwing, because
/// a half-parsed native payload must never take the search screen down.
int mihonActiveFilterCount(
  List<Map<String, dynamic>> current, {
  List<Map<String, dynamic>>? defaults,
}) {
  var count = 0;
  for (var i = 0; i < current.length; i++) {
    count += _mihonActiveStateIn(current[i], _mihonDefaultFor(current[i], defaults, i));
  }
  return count;
}

/// Whether any filter in [current] holds a non-default value.
bool mihonFilterListIsActive(
  List<Map<String, dynamic>> current, {
  List<Map<String, dynamic>>? defaults,
}) =>
    mihonActiveFilterCount(current, defaults: defaults) > 0;

final RegExp _genreFilterGroupNameRe = RegExp(
  r'(?:\b(?:genres?|tags?|themes?|categor(?:y|ies)|demographics?|content|subgenres?)\b|(?:genre|tag|theme|categor|demographic)(?:s|list|filter)|g[eéê]neros?|gener[ei]|th[eè]mes?|cat[eé]gories?|categor[ií]as?|etiquetas?|ジャンル|タグ|장르|태그|类型|标签|分类|жанр\w*|тег\w*)',
  caseSensitive: false,
  unicode: true,
);

final RegExp _nonGenreFilterGroupNameRe = RegExp(
  r'\b(?:sort|order|status|type|types|language|languages|lang|rating|ratings|year|date|chapter|chapters|source|sources|origin|country|format|formats|publication|publish|scanlator|author|artist|mode|filter\s+mode|include\s+mode|exclude\s+mode)\b',
  caseSensitive: false,
);

final RegExp _lazyGenrePromptRe = RegExp(
  r"(?:press|tap|click).{0,24}reset|(?:reset|refresh|reload).{0,32}(?:genre|tag|filter)|loading\s+(?:genres?|tags?)|(?:no|failed\s+to\s+load)\s+(?:genres?|tags?)",
  caseSensitive: false,
);

const Set<String> _kGenreFilterPlaceholders = {
  '',
  'all',
  'any',
  'none',
  'default',
  'reset',
  'refresh',
  'loading',
  'loading...',
  'no genres',
  'no tags',
  'include',
  'exclude',
  'select',
  'select genre',
  'select genres',
  'select tag',
  'select tags',
  'select category',
  'all genres',
  'all tags',
  'all categories',
  'everything',
  'unfiltered',
  'ignore',
  '-',
  '--',
  '---',
};

const Map<String, String> _kFilterGenreAccentFold = {
  '\u00E0': 'a', '\u00E1': 'a', '\u00E2': 'a', '\u00E3': 'a', '\u00E4': 'a', '\u00E5': 'a', '\u0101': 'a',
  '\u00E8': 'e', '\u00E9': 'e', '\u00EA': 'e', '\u00EB': 'e', '\u0113': 'e',
  '\u00EC': 'i', '\u00ED': 'i', '\u00EE': 'i', '\u00EF': 'i', '\u012B': 'i',
  '\u00F2': 'o', '\u00F3': 'o', '\u00F4': 'o', '\u00F5': 'o', '\u00F6': 'o', '\u014D': 'o',
  '\u00F9': 'u', '\u00FA': 'u', '\u00FB': 'u', '\u00FC': 'u', '\u016B': 'u',
  '\u00FD': 'y', '\u00FF': 'y', '\u00F1': 'n', '\u00E7': 'c',
  '\u0153': 'oe', '\u00E6': 'ae',
};

String _normalizeExtractedGenreKey(String value) {
  final lower = value.toLowerCase();
  final folded = StringBuffer();
  for (final rune in lower.runes) {
    final ch = String.fromCharCode(rune);
    folded.write(_kFilterGenreAccentFold[ch] ?? ch);
  }
  return folded
      .toString()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
}

bool _isGenreFilterContainerName(String rawName) {
  final name = rawName.trim();
  if (name.isEmpty) return false;
  if (_lazyGenrePromptRe.hasMatch(name)) return false;
  if (!_genreFilterGroupNameRe.hasMatch(name)) return false;
  final lower = name.toLowerCase();
  if (_nonGenreFilterGroupNameRe.hasMatch(name) &&
      !lower.contains('genre') &&
      !lower.contains('tag') &&
      !lower.contains('theme') &&
      !lower.contains('demographic') &&
      !lower.contains('género') &&
      !lower.contains('gênero') &&
      !lower.contains('categor')) {
    return false;
  }
  return true;
}

bool _isValidExtractedGenreLabel(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > 48) return false;
  final lower = trimmed.toLowerCase();
  if (_kGenreFilterPlaceholders.contains(lower)) return false;
  if (_lazyGenrePromptRe.hasMatch(trimmed)) return false;
  // Require at least one letter or digit (skip pure punctuation separators).
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(trimmed)) return false;
  return true;
}

/// Returns `true` when [filters] looks incomplete because the extension
/// populates genres asynchronously after the first `getFilterList()` call
/// (e.g. an empty list, an empty `Genres` group, or a `"Press 'Reset' to
/// attempt to show the genres"` prompt). Callers must not permanently cache
/// such filter lists and may retry with `forceRefresh: true`.
bool mihonFiltersNeedLazyRetry(List<MihonFilter> filters) {
  if (filters.isEmpty) return true;

  bool hasRealLabelInGroup(List<MihonFilter> items) {
    for (final item in items) {
      if ((item is MihonFilterCheckBox || item is MihonFilterTriState) &&
          _isValidExtractedGenreLabel(item.name)) {
        return true;
      }
      if (item is MihonFilterGroup && hasRealLabelInGroup(item.items)) {
        return true;
      }
    }
    return false;
  }

  bool walk(List<MihonFilter> list) {
    for (final filter in list) {
      if (filter is MihonFilterHeader &&
          _lazyGenrePromptRe.hasMatch(filter.name)) {
        return true;
      }
      if (filter is MihonFilterGroup) {
        if (_isGenreFilterContainerName(filter.name)) {
          if (filter.items.isEmpty || !hasRealLabelInGroup(filter.items)) {
            return true;
          }
        } else if (walk(filter.items)) {
          return true;
        }
      }
    }
    return false;
  }

  return walk(filters);
}

/// Extracts source-native genre/tag/theme/demographic labels from a Mihon
/// extension's `getFilterList()` tree.
///
/// Inspects [MihonFilterGroup] containers (recursively), [MihonFilterSelect]
/// controls, and flat top-level checkbox/tristate runs beneath a genre-named
/// [MihonFilterHeader], deduplicating case- and accent-insensitively across
/// Unicode scripts while preserving the source's original spelling.
List<String> extractGenreTagsFromMihonFilters(List<MihonFilter> filters) {
  final byKey = <String, String>{};

  void addLabel(String raw) {
    final trimmed = raw.trim();
    if (!_isValidExtractedGenreLabel(trimmed)) return;
    final key = _normalizeExtractedGenreKey(trimmed);
    if (key.isEmpty) return;
    byKey.putIfAbsent(key, () => trimmed);
  }

  void visitGroupItems(List<MihonFilter> items) {
    for (final item in items) {
      if (item is MihonFilterCheckBox) {
        addLabel(item.name);
      } else if (item is MihonFilterTriState) {
        addLabel(item.name);
      } else if (item is MihonFilterGroup) {
        visitGroupItems(item.items);
      }
    }
  }

  void visitTopLevel(List<MihonFilter> list) {
    var inFlatGenreSection = false;
    for (final filter in list) {
      if (filter is MihonFilterHeader) {
        inFlatGenreSection = _isGenreFilterContainerName(filter.name);
        continue;
      }
      if (filter is MihonFilterSeparator) {
        inFlatGenreSection = false;
        continue;
      }
      if (filter is MihonFilterGroup) {
        inFlatGenreSection = false;
        if (_isGenreFilterContainerName(filter.name)) {
          visitGroupItems(filter.items);
        } else {
          // Some extensions nest a "Genres" group inside a generic "Filters" group.
          visitTopLevel(filter.items);
        }
      } else if (filter is MihonFilterSelect) {
        inFlatGenreSection = false;
        if (_isGenreFilterContainerName(filter.name)) {
          for (final value in filter.values) {
            addLabel(value);
          }
        }
      } else if (inFlatGenreSection &&
          (filter is MihonFilterCheckBox || filter is MihonFilterTriState)) {
        addLabel(filter.name);
      } else {
        inFlatGenreSection = false;
      }
    }
  }

  visitTopLevel(filters);
  return byKey.values.toList();
}

/// The pristine counterpart of [filter], matched by slot when the serializer
/// kept the ordering stable and by name+type when it did not.
Map<String, dynamic>? _mihonDefaultFor(
  Map<String, dynamic> filter,
  List<Map<String, dynamic>>? defaults,
  int index,
) {
  if (defaults == null || defaults.isEmpty) return null;
  if (index < defaults.length && _mihonSameFilterShape(defaults[index], filter)) {
    return defaults[index];
  }
  for (final candidate in defaults) {
    if (_mihonSameFilterShape(candidate, filter)) return candidate;
  }
  return null;
}

bool _mihonSameFilterShape(Map<String, dynamic> a, Map<String, dynamic> b) =>
    _mihonTypeOf(a) == _mihonTypeOf(b) && a['name']?.toString() == b['name']?.toString();

String _mihonTypeOf(Map<String, dynamic> filter) =>
    filter['type']?.toString().toLowerCase() ?? '';

int _mihonIntOf(Object? value) => value is num ? value.toInt() : 0;

bool _mihonBoolOf(Object? value) => value == true;

String _mihonTextOf(Object? value) => value is String ? value : (value == null ? '' : value.toString());

/// How many states [filter] changed relative to [base] (null means the
/// canonical untouched state).
int _mihonActiveStateIn(Map<String, dynamic> filter, Map<String, dynamic>? base) {
  switch (_mihonTypeOf(filter)) {
    case 'select':
    case 'tristate':
      return _mihonIntOf(filter['state']) == _mihonIntOf(base?['state']) ? 0 : 1;

    case 'text':
      return _mihonTextOf(filter['state']).trim() == _mihonTextOf(base?['state']).trim() ? 0 : 1;

    case 'checkbox':
      return _mihonBoolOf(filter['state']) == _mihonBoolOf(base?['state']) ? 0 : 1;

    case 'sort':
      final state = filter['state'];
      if (state is! Map) return 0;
      final index = _mihonIntOf(state['index']);
      final ascending = state['ascending'] != false;
      final baseState = base?['state'];
      // Without the pristine defaults a Sort's direction is unknowable, so
      // compare the index only: a source that defaults to descending must not
      // look like an applied filter.
      if (baseState is! Map) return index == 0 ? 0 : 1;
      final baseIndex = _mihonIntOf(baseState['index']);
      final baseAscending = baseState['ascending'] != false;
      return index == baseIndex && ascending == baseAscending ? 0 : 1;

    case 'group':
      final items = filter['items'];
      if (items is! List) return 0;
      final baseItemsRaw = base?['items'];
      final baseItemMaps = baseItemsRaw is List
          ? [
              for (final b in baseItemsRaw)
                if (b is Map) Map<String, dynamic>.from(b),
            ]
          : null;
      var count = 0;
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item is! Map) continue;
        final itemMap = Map<String, dynamic>.from(item);
        final baseItem = _mihonDefaultFor(itemMap, baseItemMaps, i);
        count += _mihonActiveStateIn(itemMap, baseItem);
      }
      return count;

    default:
      // header / separator / unknown types never carry state.
      return 0;
  }
}

