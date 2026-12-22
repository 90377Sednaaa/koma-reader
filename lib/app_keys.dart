import 'package:material_ui/material_ui.dart';

/// Root navigator key.
///
/// Lives here rather than in `main.dart` so a service can present UI without
/// importing the app entry point - `main.dart` pulls in every provider and
/// screen, which would make the service untestable without booting the app.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
