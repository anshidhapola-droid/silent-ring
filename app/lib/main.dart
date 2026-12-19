import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'config.dart' as config;
import 'router.dart';
import 'services/notifications.dart';
import 'services/prefs.dart';
import 'services/push.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? setupError;
  if (!config.isConfigured) {
    setupError =
        'This build has no API URL or app key. Fill in app/lib/app_secrets.dart '
        '(copy app_secrets.example.dart), then rebuild.';
  }
  try {
    await Firebase.initializeApp();
    // Must be registered before runApp (design §5.4).
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } on Object catch (e) {
    setupError ??=
        'Firebase could not start. Is app/android/app/google-services.json in place '
        '(docs/firebase-setup.md)?\n\n$e';
  }

  await notifications.init(onResponse: _onNotificationResponse, onBackgroundResponse: notificationBackgroundResponse);
  final launch = await notifications.launchResponse();
  final onboarded = await prefs.onboarded();

  if (setupError == null) {
    push.onAlarm = openAlert;
    await push.start();
    // FR-50: re-register on every start. A failure here is retried on the next start or token refresh.
    push.register().catchError((Object e) => debugPrint('register on start failed: $e'));
  }

  final launchRing = launch != null && launch.actionId != ackActionId ? RingPayload.decode(launch.payload) : null;
  if (launch?.actionId == ackActionId) _onNotificationResponse(launch!);

  runApp(
    SilentRingApp(
      setupError: setupError,
      initialRoutes: [
        onboarded ? Routes.home : Routes.onboarding,
        if (onboarded && launchRing != null) Routes.alert,
      ],
      launchRing: launchRing,
    ),
  );
}

/// A ring notification was tapped, its full-screen intent fired, or an action was pressed while
/// the app was running.
void _onNotificationResponse(NotificationResponse response) {
  final ring = RingPayload.decode(response.payload);
  if (ring == null) return;
  if (response.actionId == ackActionId) {
    acknowledgeRing(ring)
        .then((_) => emitPushEvent(AckEvent(ring.ringId, '')))
        .catchError((Object e) => debugPrint('ack from notification failed: $e'));
    return;
  }
  openAlert(ring);
}

class SilentRingApp extends StatelessWidget {
  const SilentRingApp({super.key, this.setupError, required this.initialRoutes, this.launchRing});

  final String? setupError;
  final List<String> initialRoutes;
  final RingPayload? launchRing;

  @override
  Widget build(BuildContext context) {
    if (setupError != null) {
      return MaterialApp(
        title: 'Silent Ring',
        theme: buildTheme(),
        debugShowCheckedModeBanner: false,
        navigatorKey: navigatorKey,
        onGenerateRoute: onGenerateRoute,
        home: _SetupErrorScreen(message: setupError!),
      );
    }
    return MaterialApp(
      title: 'Silent Ring',
      theme: buildTheme(),
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      onGenerateRoute: onGenerateRoute,
      onGenerateInitialRoutes: (_) => [
        for (final name in initialRoutes)
          onGenerateRoute(RouteSettings(name: name, arguments: name == Routes.alert ? launchRing : null))!,
      ],
    );
  }
}

class _SetupErrorScreen extends StatelessWidget {
  const _SetupErrorScreen({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            Text('Silent Ring needs setting up', style: AppText.title),
            const SizedBox(height: 12),
            Text(message, style: AppText.body),
            if (kDebugMode) ...[
              const SizedBox(height: 24),
              OutlinedButton(
                onPressed: () => Navigator.pushNamed(context, Routes.gallery),
                child: const Text('Open widget gallery'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
