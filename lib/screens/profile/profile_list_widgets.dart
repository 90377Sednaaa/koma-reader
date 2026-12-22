import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';

/// Grouped list container shared across Profile, Data & Storage, and Settings
/// so every row across the hub and its sub-screens shares one visual grammar.
class ProfileListCard extends StatelessWidget {
  const ProfileListCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return KomaGlassCard(
      child: Column(children: children),
    );
  }
}

/// Labelled section group for Settings and Data & Storage screens.
class ProfileSectionGroup extends StatelessWidget {
  const ProfileSectionGroup({
    super.key,
    required this.label,
    required this.children,
  });

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            label.toUpperCase(),
            style: context.komaText.eyebrow,
          ),
        ),
        ProfileListCard(children: children),
      ],
    );
  }
}

/// Hairline separator aligned with row text (past the leading icon column).
class ProfileListDivider extends StatelessWidget {
  const ProfileListDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Divider(
      color: context.komaHairline(const Color(0x12FFFFFF)),
      height: 1,
      indent: 58,
    );
  }
}

/// Standard monochrome Operate-mode row for Profile and Settings lists.
///
/// Rows are compact by default so every hub screen (Profile, Settings,
/// Data & Storage, About) shares the same vertical rhythm; pass
/// `dense: false` only when a row genuinely needs extra breathing room.
class ProfileListTile extends StatelessWidget {
  const ProfileListTile({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.dense = true,
  }) : assert(icon != null || leading != null);

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return ListTile(
      onTap: onTap,
      dense: dense,
      visualDensity: dense
          ? const VisualDensity(horizontal: 0, vertical: -1)
          : VisualDensity.standard,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 18,
        vertical: dense ? 1 : 4,
      ),
      leading: leading ??
          (icon != null
              ? Icon(icon, size: 21, color: colors.textMuted)
              : null),
      title: Text(
        title,
        style: context.komaText.bodyStrong,
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.komaText.bodySmall,
            )
          : null,
      trailing: trailing ??
          Icon(Icons.chevron_right_rounded, color: colors.textMuted),
    );
  }
}

/// Compact human-readable byte size (e.g. `420 KB`, `12 MB`).
String formatStorageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  }
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}
