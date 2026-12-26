/// Universal single-row top app bar height across every shell tab and pushed
/// screen (matches Material's standard 56dp toolbar height).
const double kKomaAppBarHeight = 56.0;

/// Extra breathing room between shell-tab scroll content and the floating
/// nav pill. Combine with `MediaQuery.paddingOf(context).bottom`, which the
/// shell's `extendBody` Scaffold already inflates to the nav bar's full
/// height (system inset + bar), so content always scrolls clear of it.
const double kShellBottomClearance = 16;
