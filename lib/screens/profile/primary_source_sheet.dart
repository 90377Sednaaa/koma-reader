import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/source_logo.dart';

enum _PrimarySourceRowKind { hint, label, source, spacer }

class _PrimarySourceRow {
  const _PrimarySourceRow.hint()
      : kind = _PrimarySourceRowKind.hint,
        text = null,
        id = null,
        lang = null;

  const _PrimarySourceRow.label(this.text)
      : kind = _PrimarySourceRowKind.label,
        id = null,
        lang = null;

  const _PrimarySourceRow.source({
    required this.id,
    required String name,
    this.lang,
  })  : kind = _PrimarySourceRowKind.source,
        text = name;

  const _PrimarySourceRow.spacer()
      : kind = _PrimarySourceRowKind.spacer,
        text = null,
        id = null,
        lang = null;

  final _PrimarySourceRowKind kind;
  final String? text;
  final String? id;
  final String? lang;

  double get estimatedHeight => switch (kind) {
        _PrimarySourceRowKind.hint => 30.0,
        _PrimarySourceRowKind.label => 30.0,
        _PrimarySourceRowKind.source => 56.0,
        _PrimarySourceRowKind.spacer => 10.0,
      };
}

/// Body of the Profile "Primary source" sheet.
///
/// [KomaGlassSheet] caps the sheet at a fraction of the screen height and hands
/// its body a bounded `Flexible`, so the rows scroll lazily via [ListView.builder].
class PrimarySourceSheet extends StatelessWidget {
  const PrimarySourceSheet({super.key, required this.onSelected});

  /// Called with the chosen source id. The caller owns dismissal.
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final items = <_PrimarySourceRow>[
      const _PrimarySourceRow.hint(),
      const _PrimarySourceRow.label('KOMA ORIGINAL SOURCES'),
      for (final source in catalog.komaSources)
        _PrimarySourceRow.source(id: source.id, name: source.name),
      if (catalog.visibleExtensionSources.isNotEmpty) ...[
        const _PrimarySourceRow.spacer(),
        const _PrimarySourceRow.label('COMMUNITY EXTENSIONS'),
        for (final source in catalog.visibleExtensionSources)
          _PrimarySourceRow.source(
            id: source.id,
            name: source.name,
            lang: source.langAcronym,
          ),
      ],
    ];

    var estimatedHeight = 16.0;
    for (final item in items) {
      estimatedHeight += item.estimatedHeight;
    }

    return RadioGroup<String>(
      groupValue: catalog.primarySourceId,
      onChanged: (id) {
        if (id == null) return;
        onSelected(id);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 420.0;
          return SizedBox(
            height: math.min(estimatedHeight, maxH),
            child: ListView.builder(
              primary: false,
              padding: const EdgeInsets.only(bottom: 10),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return switch (item.kind) {
                  _PrimarySourceRowKind.hint => _hint(context),
                  _PrimarySourceRowKind.label => _label(context, item.text!),
                  _PrimarySourceRowKind.spacer => const SizedBox(height: 10),
                  _PrimarySourceRowKind.source =>
                    _tile(context, item.id!, item.text!, lang: item.lang),
                };
              },
            ),
          );
        },
      ),
    );
  }

  Widget _hint(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
        child: Text(
          'Chapters load from this source first.',
          style: context.komaText.bodySmall,
        ),
      );

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Text(
          text,
          style: context.komaText.eyebrow,
        ),
      );

  Widget _tile(
    BuildContext context,
    String id,
    String name, {
    String? lang,
  }) {
    final colors = context.komaColors;
    return RadioListTile<String>(
      value: id,
      activeColor: colors.primary,
      secondary: SourceLogo(sourceId: id, size: 24, borderRadius: 5),
      title: Row(
        children: [
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.komaText.bodyStrong,
            ),
          ),
          if (lang != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: colors.surfaceHigh.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: Text(
                lang,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: colors.textMuted,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
