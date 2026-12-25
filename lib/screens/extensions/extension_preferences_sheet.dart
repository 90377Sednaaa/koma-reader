import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../widgets/pressable.dart';

/// Opens a glass modal sheet displaying a `ConfigurableSource`'s native
/// preferences (mirror domain, image quality, language, etc.).
Future<void> showExtensionPreferencesSheet(
  BuildContext context, {
  required String sourceId,
  required String sourceName,
  MihonExtensionService? service,
  VoidCallback? onOpenWebView,
}) {
  return showKomaSheetModal<void>(
    context: context,
    builder: (_) => _ExtensionPreferencesSheet(
      sourceId: sourceId,
      sourceName: sourceName,
      service: service ?? MihonExtensionService.instance,
      onOpenWebView: onOpenWebView,
    ),
  );
}

class _ExtensionPreferencesSheet extends StatefulWidget {
  const _ExtensionPreferencesSheet({
    required this.sourceId,
    required this.sourceName,
    required this.service,
    this.onOpenWebView,
  });

  final String sourceId;
  final String sourceName;
  final MihonExtensionService service;
  final VoidCallback? onOpenWebView;

  @override
  State<_ExtensionPreferencesSheet> createState() =>
      _ExtensionPreferencesSheetState();
}

class _ExtensionPreferencesSheetState
    extends State<_ExtensionPreferencesSheet> {
  List<Map<String, dynamic>> _prefs = const [];
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    final result = await widget.service.getSourcePreferencesDetailed(
      widget.sourceId,
    );
    if (!mounted) return;
    setState(() {
      _prefs = result.items;
      _loadError = result.error;
      _loading = false;
    });
  }

  Future<void> _save(int index, String key, dynamic value) async {
    unawaited(HapticFeedback.selectionClick());
    final ok = await widget.service.setSourcePreference(
      widget.sourceId,
      key,
      value,
    );
    if (!mounted) return;
    if (ok) {
      setState(() {
        final copy = Map<String, dynamic>.from(_prefs[index]);
        if (copy['type'] == 'multiselect') {
          copy['values'] = value;
        } else {
          copy['value'] = value;
        }
        _prefs = [
          for (var i = 0; i < _prefs.length; i++) i == index ? copy : _prefs[i],
        ];
      });
      // Re-read preferences silently so dependent toggles or dynamic summaries
      // modified by the extension's onPreferenceChangeListener appear immediately.
      unawaited(_load(silent: true));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save preference'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _clickAction(String key) async {
    unawaited(HapticFeedback.selectionClick());
    final ok = await widget.service.clickSourcePreference(widget.sourceId, key);
    if (!mounted) return;
    if (ok) {
      unawaited(_load(silent: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return KomaGlassSheet(
      title: widget.sourceName,
      subtitle: 'Extension settings',
      maxHeight: MediaQuery.sizeOf(context).height * 0.78,
      avoidKeyboard: true,
      child: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: KomaMorphingLoader(size: 28)),
            )
          : _loadError != null
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 32,
                        color: AppColors.danger,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Could not load source settings.\n$_loadError',
                        textAlign: TextAlign.center,
                        style: context.komaText.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.tonalIcon(
                        key: const Key('extension_prefs_retry_button'),
                        onPressed: () => _load(),
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              : _prefs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        size: 32,
                        color: colors.textMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No configurable settings for this source.',
                        textAlign: TextAlign.center,
                        style: context.komaText.bodySmall,
                      ),
                      if (widget.onOpenWebView != null) ...[
                        const SizedBox(height: 16),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            widget.onOpenWebView!();
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 17),
                          label: const Text('Open in WebView'),
                        ),
                      ],
                    ],
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  itemCount: _prefs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) =>
                      _buildItem(context, colors, index, _prefs[index]),
                ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    KomaColors colors,
    int index,
    Map<String, dynamic> pref,
  ) {
    final type = pref['type']?.toString() ?? '';
    final key = pref['key']?.toString() ?? '';
    final title = pref['title']?.toString() ?? key;
    final summary = pref['summary']?.toString();
    final enabled = pref['enabled'] != false;

    final cardDecoration = BoxDecoration(
      color: colors.surfaceHigh.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
      ),
    );

    switch (type) {
      case 'switch':
        final value = pref['value'] == true;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: cardDecoration,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: context.komaText.bodySmallStrong),
                    if (summary != null && summary.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        summary,
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Switch(
                value: value,
                onChanged: enabled ? (v) => _save(index, key, v) : null,
              ),
            ],
          ),
        );

      case 'list':
        final entries =
            (pref['entries'] as List?)?.map((e) => e.toString()).toList() ??
                const <String>[];
        final entryValues =
            (pref['entryValues'] as List?)?.map((e) => e.toString()).toList() ??
                const <String>[];
        final current = pref['value']?.toString();
        final currentIdx = entryValues.indexOf(current ?? '');
        final currentLabel = currentIdx >= 0 && currentIdx < entries.length
            ? entries[currentIdx]
            : (current ?? 'Default');

        return PressableScale(
          onTap: enabled && entries.isNotEmpty
              ? () => _pickListValue(
                    index: index,
                    key: key,
                    title: title,
                    entries: entries,
                    entryValues: entryValues,
                    currentValue: current,
                  )
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: cardDecoration,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: context.komaText.bodySmallStrong),
                      const SizedBox(height: 2),
                      Text(
                        summary != null && summary.trim().isNotEmpty
                            ? (summary.contains('%s')
                                ? summary.replaceAll('%s', currentLabel)
                                : '$summary · $currentLabel')
                            : currentLabel,
                        style: context.komaText.meta.copyWith(
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        );

      case 'multiselect':
        final entries =
            (pref['entries'] as List?)?.map((e) => e.toString()).toList() ??
                const <String>[];
        final entryValues =
            (pref['entryValues'] as List?)?.map((e) => e.toString()).toList() ??
                const <String>[];
        final selected =
            (pref['values'] as List?)?.map((e) => e.toString()).toSet() ??
                <String>{};

        return PressableScale(
          onTap: enabled && entries.isNotEmpty
              ? () => _pickMultiSelectValues(
                    index: index,
                    key: key,
                    title: title,
                    entries: entries,
                    entryValues: entryValues,
                    selected: selected,
                  )
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: cardDecoration,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: context.komaText.bodySmallStrong),
                      const SizedBox(height: 2),
                      Text(
                        selected.isEmpty
                            ? 'None selected'
                            : '${selected.length} selected',
                        style: context.komaText.meta.copyWith(
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        );

      case 'text':
        final current = pref['value']?.toString() ?? '';
        return PressableScale(
          onTap: enabled
              ? () => _editTextValue(
                    index: index,
                    key: key,
                    title: pref['dialogTitle']?.toString() ?? title,
                    message: pref['dialogMessage']?.toString(),
                    currentValue: current,
                  )
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: cardDecoration,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: context.komaText.bodySmallStrong),
                      const SizedBox(height: 2),
                      Text(
                        current.isNotEmpty
                            ? current
                            : (summary?.trim().isNotEmpty == true
                                ? summary!
                                : 'Tap to edit'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.meta.copyWith(
                          color: current.isNotEmpty
                              ? colors.primary
                              : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.edit_outlined,
                  size: 17,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        );

      case 'category':
        return Padding(
          padding: const EdgeInsets.only(top: 8, left: 4, bottom: 2),
          child: Text(
            title.toUpperCase(),
            style: context.komaText.eyebrow.copyWith(
              color: colors.textMuted,
            ),
          ),
        );

      case 'action':
        final clickable = pref['clickable'] == true;
        return PressableScale(
          onTap: enabled && clickable ? () => _clickAction(key) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: cardDecoration,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: context.komaText.bodySmallStrong),
                      if (summary != null && summary.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (clickable)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.textMuted,
                  ),
              ],
            ),
          ),
        );

      default:
        return const SizedBox.shrink();
    }
  }

  Future<void> _pickListValue({
    required int index,
    required String key,
    required String title,
    required List<String> entries,
    required List<String> entryValues,
    required String? currentValue,
  }) async {
    final colors = context.komaColors;
    final picked = await showKomaGlassDialog<String>(
      context: context,
      title: title,
      content: SizedBox(
        width: double.maxFinite,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: entries.length,
          itemBuilder: (ctx, i) {
            final val = i < entryValues.length ? entryValues[i] : entries[i];
            final selected = val == currentValue;
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                entries[i],
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.primary : colors.textPrimary,
                ),
              ),
              trailing: selected
                  ? Icon(Icons.check_rounded, size: 18, color: colors.primary)
                  : null,
              onTap: () => Navigator.of(ctx).pop(val),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
    if (picked != null) {
      await _save(index, key, picked);
    }
  }

  Future<void> _pickMultiSelectValues({
    required int index,
    required String key,
    required String title,
    required List<String> entries,
    required List<String> entryValues,
    required Set<String> selected,
  }) async {
    final draft = Set<String>.from(selected);
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: title,
      content: StatefulBuilder(
        builder: (ctx, setDialogState) => SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: entries.length,
            itemBuilder: (_, i) {
              final val = i < entryValues.length ? entryValues[i] : entries[i];
              final checked = draft.contains(val);
              return CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(entries[i], style: const TextStyle(fontSize: 13.5)),
                value: checked,
                onChanged: (v) {
                  setDialogState(() {
                    if (v == true) {
                      draft.add(val);
                    } else {
                      draft.remove(val);
                    }
                  });
                },
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Save'),
        ),
      ],
    );
    if (confirmed == true) {
      await _save(index, key, draft.toList());
    }
  }

  Future<void> _editTextValue({
    required int index,
    required String key,
    required String title,
    String? message,
    required String currentValue,
  }) async {
    final controller = TextEditingController(text: currentValue);
    try {
      final result = await showKomaGlassDialog<String>(
        context: context,
        title: title,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message != null && message.trim().isNotEmpty) ...[
              Text(message, style: const TextStyle(fontSize: 12.5)),
              const SizedBox(height: 10),
            ],
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Enter value',
                isDense: true,
              ),
              onSubmitted: (v) => Navigator.of(context).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      );
      if (result != null) {
        await _save(index, key, result);
      }
    } finally {
      controller.dispose();
    }
  }
}
