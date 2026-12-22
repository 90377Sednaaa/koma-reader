import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Koma brand mark: the uploaded logo asset in a frosted-glass tile.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    // Center so stretched Column parents cannot widen the tile.
    return Center(
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.08),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(size * 0.24),
          border: Border.all(
            color: context.komaHairline(
              Colors.white.withValues(alpha: 0.14),
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.25),
              blurRadius: 12,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.2),
          child: Image.asset('assets/logo/Koma.png', fit: BoxFit.contain),
        ),
      ),
    );
  }
}
