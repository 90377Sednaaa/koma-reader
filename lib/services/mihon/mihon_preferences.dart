import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mihon_extension_model.dart';

/// Snapshot of persisted Mihon extension preferences loaded at startup.
class MihonPreferencesSnapshot {
  const MihonPreferencesSnapshot({
    required this.repos,
    required this.excludedFromGlobalSearch,
    required this.showNsfw,
    required this.globalIncognito,
    required this.incognitoExtensions,
    required this.disabledSources,
    required this.enabledLanguages,
    this.multiLanguageEnabled = true,
    required this.repoSourcesByPkg,
    required this.signaturesByPkg,
    this.repoMetadataByUrl = const {},
    this.repoNamesByPkg = const {},
  });

  final List<String>? repos;
  final Set<String> excludedFromGlobalSearch;
  final bool showNsfw;
  final bool globalIncognito;
  final Set<String> incognitoExtensions;
  final Set<String> disabledSources;
  final Set<String> enabledLanguages;
  final bool multiLanguageEnabled;
  final Map<String, List<MihonSourceInfo>> repoSourcesByPkg;
  final Map<String, String> signaturesByPkg;
  final Map<String, MihonRepoMetadata> repoMetadataByUrl;
  final Map<String, String> repoNamesByPkg;
}

/// Encapsulates all SharedPreferences persistence for [MihonExtensionService].
class MihonPreferences {
  MihonPreferences();

  static const String reposPrefKey = 'mihon_extension_repos';
  static const String excludedFromGlobalSearchPrefKey =
      'mihon_excluded_global_search_sources';
  static const String nsfwPrefKey = 'mihon_show_nsfw_extensions';
  static const String globalIncognitoPrefKey = 'koma_global_incognito';
  static const String incognitoExtensionsPrefKey = 'koma_incognito_extensions';
  static const String disabledSourcesPrefKey =
      'koma_disabled_extension_sources';
  static const String enabledLanguagesPrefKey =
      'koma_enabled_extension_languages';
  static const String multiLanguageEnabledPrefKey =
      'koma_multi_language_enabled';
  static const String pkgSourcesCachePrefKey = 'mihon_pkg_sources_cache';
  static const String pkgSignaturesCachePrefKey = 'mihon_pkg_signatures';
  static const String repoMetadataCachePrefKey = 'mihon_repo_metadata_v1';
  static const String pkgRepoNamesCachePrefKey = 'mihon_pkg_repo_names_v1';

  String? _lastPersistedSourcesCache;
  String? _lastPersistedSignatures;
  String? _lastPersistedRepoNames;

  /// Reads all persisted Mihon settings and caches in one `SharedPreferences`
  /// lookup.
  Future<MihonPreferencesSnapshot> load() async {
    final prefs = await SharedPreferences.getInstance();
    final savedRepos = prefs.getStringList(reposPrefKey);
    final savedExcluded = prefs.getStringList(excludedFromGlobalSearchPrefKey);
    final showNsfw = prefs.getBool(nsfwPrefKey) ?? false;
    final globalIncognito = prefs.getBool(globalIncognitoPrefKey) ?? false;
    final savedIncognito = prefs.getStringList(incognitoExtensionsPrefKey);
    final savedDisabled = prefs.getStringList(disabledSourcesPrefKey);
    final savedEnabledLanguages = prefs.getStringList(enabledLanguagesPrefKey);
    final multiLanguageEnabled =
        prefs.getBool(multiLanguageEnabledPrefKey) ?? true;

    final repoSourcesByPkg = <String, List<MihonSourceInfo>>{};
    final cachedSourcesJson = prefs.getString(pkgSourcesCachePrefKey);
    _lastPersistedSourcesCache = cachedSourcesJson;
    if (cachedSourcesJson != null && cachedSourcesJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedSourcesJson);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final rawList = entry.value;
            if (rawList is List) {
              repoSourcesByPkg[entry.key.toString()] = rawList
                  .whereType<Map>()
                  .map(
                    (s) => MihonSourceInfo.fromJson(Map<String, dynamic>.from(s)),
                  )
                  .toList();
            }
          }
        }
      } catch (_) {}
    }

    final signaturesByPkg = <String, String>{};
    final cachedSignaturesJson = prefs.getString(pkgSignaturesCachePrefKey);
    _lastPersistedSignatures = cachedSignaturesJson;
    if (cachedSignaturesJson != null && cachedSignaturesJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedSignaturesJson);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final value = entry.value;
            if (value is String && value.isNotEmpty) {
              signaturesByPkg[entry.key.toString()] = value;
            }
          }
        }
      } catch (_) {}
    }

    final repoMetadataByUrl = <String, MihonRepoMetadata>{};
    final cachedRepoMetaJson = prefs.getString(repoMetadataCachePrefKey);
    if (cachedRepoMetaJson != null && cachedRepoMetaJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedRepoMetaJson);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.value is Map) {
              final meta = MihonRepoMetadata.fromJson(
                Map<String, dynamic>.from(entry.value as Map),
              );
              if (!meta.isEmpty) {
                repoMetadataByUrl[entry.key.toString()] = meta;
              }
            }
          }
        }
      } catch (_) {}
    }

    final repoNamesByPkg = <String, String>{};
    final cachedRepoNamesJson = prefs.getString(pkgRepoNamesCachePrefKey);
    _lastPersistedRepoNames = cachedRepoNamesJson;
    if (cachedRepoNamesJson != null && cachedRepoNamesJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(cachedRepoNamesJson);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final value = entry.value;
            if (value is String && value.trim().isNotEmpty) {
              repoNamesByPkg[entry.key.toString()] = value.trim();
            }
          }
        }
      } catch (_) {}
    }

    return MihonPreferencesSnapshot(
      repos: (savedRepos != null && savedRepos.isNotEmpty) ? savedRepos : null,
      excludedFromGlobalSearch: savedExcluded?.toSet() ?? <String>{},
      showNsfw: showNsfw,
      globalIncognito: globalIncognito,
      incognitoExtensions: savedIncognito?.toSet() ?? <String>{},
      disabledSources: savedDisabled?.toSet() ?? <String>{},
      enabledLanguages: savedEnabledLanguages
              ?.map((l) => l.trim().toLowerCase())
              .where((l) => l.isNotEmpty)
              .toSet() ??
          <String>{},
      multiLanguageEnabled: multiLanguageEnabled,
      repoSourcesByPkg: repoSourcesByPkg,
      signaturesByPkg: signaturesByPkg,
      repoMetadataByUrl: repoMetadataByUrl,
      repoNamesByPkg: repoNamesByPkg,
    );
  }

  Future<void> setGlobalIncognito(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(globalIncognitoPrefKey, value);
  }

  Future<void> setIncognitoExtensions(Set<String> pkgs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(incognitoExtensionsPrefKey, pkgs.toList());
  }

  Future<void> setDisabledSources(Set<String> sourceIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(disabledSourcesPrefKey, sourceIds.toList());
  }

  Future<void> setEnabledLanguages(Set<String> languages) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(enabledLanguagesPrefKey, languages.toList());
  }

  Future<void> setMultiLanguageEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(multiLanguageEnabledPrefKey, value);
  }

  Future<void> setShowNsfw(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(nsfwPrefKey, value);
  }

  Future<void> setRepositories(List<String> repos) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(reposPrefKey, repos);
  }

  Future<void> setRepoMetadata(
    Map<String, MihonRepoMetadata> metadataByUrl,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode({
        for (final e in metadataByUrl.entries)
          if (!e.value.isEmpty) e.key: e.value.toJson(),
      });
      await prefs.setString(repoMetadataCachePrefKey, encoded);
    } catch (_) {}
  }

  Future<void> setExcludedFromGlobalSearch(Set<String> sourceIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      excludedFromGlobalSearchPrefKey,
      sourceIds.toList(),
    );
  }

  /// Persists the installed-package source metadata and signing fingerprints
  /// only when their encoded JSON actually changed.
  Future<void> persistInstalledCaches({
    required Set<String> installedPkgs,
    required Map<String, List<MihonSourceInfo>> repoSourcesByPkg,
    required Map<String, String> signaturesByPkg,
    Map<String, String>? repoNamesByPkg,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final filteredMap = <String, dynamic>{};
      for (final entry in repoSourcesByPkg.entries) {
        if (installedPkgs.contains(entry.key)) {
          filteredMap[entry.key] =
              entry.value.map((s) => s.toJson()).toList();
        }
      }
      final encoded = jsonEncode(filteredMap);
      if (encoded != _lastPersistedSourcesCache) {
        _lastPersistedSourcesCache = encoded;
        await prefs.setString(pkgSourcesCachePrefKey, encoded);
      }
      final signatureMap = <String, String>{
        for (final entry in signaturesByPkg.entries)
          if (installedPkgs.contains(entry.key)) entry.key: entry.value,
      };
      final signatureEncoded = jsonEncode(signatureMap);
      if (signatureEncoded != _lastPersistedSignatures) {
        _lastPersistedSignatures = signatureEncoded;
        await prefs.setString(pkgSignaturesCachePrefKey, signatureEncoded);
      }
      if (repoNamesByPkg != null) {
        final repoNameMap = <String, String>{
          for (final entry in repoNamesByPkg.entries)
            if (installedPkgs.contains(entry.key) && entry.value.trim().isNotEmpty)
              entry.key: entry.value.trim(),
        };
        final repoNamesEncoded = jsonEncode(repoNameMap);
        if (repoNamesEncoded != _lastPersistedRepoNames) {
          _lastPersistedRepoNames = repoNamesEncoded;
          await prefs.setString(pkgRepoNamesCachePrefKey, repoNamesEncoded);
        }
      }
    } catch (_) {}
  }
}
