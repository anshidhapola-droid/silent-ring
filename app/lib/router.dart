import 'package:flutter/material.dart';

import 'screens/alert_screen.dart';
import 'screens/gallery_screen.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/settings_screen.dart';
import 'services/notifications.dart';

/// Named routes (design §5.2). `/alert` takes a [RingPayload] as its argument.
abstract final class Routes {
  static const onboarding = '/onboarding';
  static const home = '/home';
  static const alert = '/alert';
  static const settings = '/settings';

  /// Debug-only widget gallery (T4.1a).
  static const gallery = '/gallery';
}

final navigatorKey = GlobalKey<NavigatorState>();

/// The ring whose alert screen is open, so a tap on its notification (or a second push) doesn't
/// open it twice.
String? activeAlertRingId;

Route<dynamic>? onGenerateRoute(RouteSettings settings) {
  final Widget page = switch (settings.name) {
    Routes.onboarding => const OnboardingScreen(),
    Routes.home => const HomeScreen(),
    Routes.settings => const SettingsScreen(),
    Routes.gallery => const GalleryScreen(),
    Routes.alert when settings.arguments is RingPayload => AlertScreen(ring: settings.arguments! as RingPayload),
    _ => const HomeScreen(),
  };
  return MaterialPageRoute<void>(builder: (_) => page, settings: settings);
}

/// Shows the alert screen for [ring] on top of whatever is open.
void openAlert(RingPayload ring) {
  if (activeAlertRingId == ring.ringId) return;
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  activeAlertRingId = ring.ringId;
  nav.pushNamed(Routes.alert, arguments: ring);
}

/// Leaves the alert screen: back to whatever was underneath, or home after a cold start.
void closeAlert(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.pop();
  } else {
    nav.pushReplacementNamed(Routes.home);
  }
}
