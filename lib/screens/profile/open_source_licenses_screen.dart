import 'package:material_ui/material_ui.dart';

import '../../services/open_source_licenses_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';

/// Mihon-inspired Open Source Licenses screen displaying Flutter/Dart
/// packages, native Android libraries, and bundled font attributions.
class OpenSourceLicensesScreen extends StatefulWidget {
  const OpenSourceLicensesScreen({
    super.key,
    this.loader,
  });

  final Future<List<LibraryLicenseInfo>> Function()? loader;

  @override
  State<OpenSourceLicensesScreen> createState() =>
      _OpenSourceLicensesScreenState();
}

class _OpenSourceLicensesScreenState extends State<OpenSourceLicensesScreen> {
  final TextEditingController _searchController = TextEditingController();
  late final Future<List<LibraryLicenseInfo>> _licensesFuture;
  bool _searching = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _licensesFuture = (widget.loader ?? OpenSourceLicensesService.loadAll)();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  List<LibraryLicenseInfo> _filter(List<LibraryLicenseInfo> items) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return items;
    return items.where((item) {
      return item.name.toLowerCase().contains(q) ||
          (item.author?.toLowerCase().contains(q) ?? false) ||
          item.licenseName.toLowerCase().contains(q);
    }).toList();
  }

  Color _badgeForeground(KomaColors colors, bool isDark) {
    final lum = colors.primary.computeLuminance();
    if (isDark) {
      return lum < 0.18 ? colors.textPrimary : colors.primary;
    }
    return lum > 0.35 ? colors.textPrimary : colors.primary;
  }

  void _showLicenseDetail(LibraryLicenseInfo item) {
    final colors = context.komaColors;
    final metaParts = <String>[
      if (item.version != null && item.version!.isNotEmpty) 'v${item.version}',
      if (item.author != null && item.author!.isNotEmpty) item.author!,
      item.licenseName,
    ];
    showKomaGlassDialog<void>(
      context: context,
      title: item.name,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                metaParts.join(' • '),
                style: context.komaText.meta,
              ),
              const SizedBox(height: 12),
              SelectableText(
                item.licenseText,
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final badgeFg = _badgeForeground(colors, isDark);

    return Scaffold(
      backgroundColor: colors.background,
      body: KomaFrostedPageLayout(
        topBarHeight: _searching
            ? kKomaAppTopBarHeight + 62.0
            : kKomaAppTopBarHeight,
        topBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTopBar(
              title: 'Open source licenses',
              plainBack: true,
              showDownloads: false,
              actions: [
                IconButton(
                  tooltip: _searching ? 'Close search' : 'Search libraries',
                  onPressed: _toggleSearch,
                  icon: Icon(
                    _searching ? Icons.close_rounded : Icons.search_rounded,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: _searching
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        style: context.komaText.body,
                        onChanged: (value) => setState(() => _query = value),
                        decoration: InputDecoration(
                          hintText: 'Search libraries, authors, or licenses…',
                          hintStyle: context.komaText.bodySmall,
                          filled: true,
                          fillColor: colors.surface,
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: colors.textMuted,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: context.komaHairline(
                                const Color(0x14FFFFFF),
                              ),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: context.komaHairline(
                                const Color(0x14FFFFFF),
                              ),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: colors.primary),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        bodyBuilder: (context, topInset) =>
            FutureBuilder<List<LibraryLicenseInfo>>(
          future: _licensesFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: colors.primary,
                  ),
                ),
              );
            }
            if (snapshot.hasError) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Could not load open-source licenses.',
                      style: context.komaText.body.copyWith(
                        color: colors.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              );
            }

            final filtered = _filter(snapshot.data ?? const []);
            if (filtered.isEmpty) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No matching libraries found.',
                      style: context.komaText.body.copyWith(
                        color: colors.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              );
            }

            return ListView.separated(
              clipBehavior: Clip.none,
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                0,
                topInset,
                0,
                MediaQuery.paddingOf(context).bottom + 24,
              ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      indent: 20,
                      endIndent: 20,
                      color: context.komaHairline(const Color(0x12FFFFFF)),
                    ),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      return InkWell(
                        onTap: () => _showLicenseDetail(item),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.komaText.bodyStrong,
                                    ),
                                  ),
                                  if (item.version != null &&
                                      item.version!.isNotEmpty) ...[
                                    const SizedBox(width: 12),
                                    Text(
                                      item.version!,
                                      style: context.komaText.meta,
                                    ),
                                  ],
                                ],
                              ),
                              if (item.author != null &&
                                  item.author!.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  item.author!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.komaText.bodySmall,
                                ),
                              ],
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.primary.withValues(
                                    alpha: isDark ? 0.16 : 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  item.licenseName,
                                  style: context.komaText.label.copyWith(
                                    color: badgeFg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
          },
        ),
      ),
    );
  }
}
