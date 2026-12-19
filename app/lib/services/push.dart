import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';
import 'notifications.dart';
import 'prefs.dart';

/// FCM token handling and ring/ack message handling (design §5.3, §5.4).

/// FCM background handler. Runs in its own isolate while the app is in the background, swiped
/// away or the phone is in Doze. Must stay a top-level `@pragma('vm:entry-point')` function.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  await notifications.init(onBackgroundResponse: notificationBackgroundResponse);
  await handlePushData(message.data);
}

/// "I've seen it" pressed on a notification while the app isn't running (background isolate).
@pragma('vm:entry-point')
Future<void> notificationBackgroundResponse(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  if (response.actionId != ackActionId) return;
  final ring = RingPayload.decode(response.payload);
  if (ring == null) return;
  try {
    await acknowledgeRing(ring);
  } on ApiException catch (e) {
    debugPrint('ack from notification failed: $e');
  }
}

sealed class PushEvent {
  const PushEvent();
  String get ringId;
}

class RingEvent extends PushEvent {
  const RingEvent(this.ring);
  final RingPayload ring;
  @override
  String get ringId => ring.ringId;
}

class AckEvent extends PushEvent {
  const AckEvent(this.ringId, this.ackByName);
  @override
  final String ringId;
  final String ackByName;
}

final StreamController<PushEvent> _events = StreamController<PushEvent>.broadcast();

/// Ring and ack pushes received while the app is in the foreground. The home screen refreshes on
/// any event (FR-49); the alert screen listens for an ack of its ring (FR-47).
Stream<PushEvent> get pushEvents => _events.stream;

/// For events that happen locally, such as an ack from a notification action.
void emitPushEvent(PushEvent event) => _events.add(event);

/// Shows the right notification for a push. Shared by the background handler and the foreground
/// listener. Returns the event, or null for an unknown or ignored message.
Future<PushEvent?> handlePushData(Map<String, dynamic> data) async {
  final ringId = data['ringId'] as String?;
  if (ringId == null || ringId.isEmpty) return null;
  switch (data['type']) {
    case 'ring':
      // A phone that has been unregistered (or not finished onboarding) stays quiet.
      if (!await prefs.onboarded()) return null;
      final ring = RingPayload(ringId: ringId, ts: DateTime.tryParse(data['ts'] as String? ?? '') ?? DateTime.now());
      if (await prefs.mode() == AlertMode.alarm) {
        await notifications.showRingAlarm(ring);
      } else {
        await notifications.showRingNormal(ring);
      }
      return RingEvent(ring);
    case 'ack':
      await notifications.cancelForRing(ringId);
      return AckEvent(ringId, data['ackByName'] as String? ?? 'someone');
  }
  return null;
}

/// Stops this phone's alert for [ring] and tells the backend (FR-46), retrying network errors.
/// Test alerts are only cancelled locally. Throws [ApiException] once the retries run out.
Future<AckResult> acknowledgeRing(RingPayload ring, {Api? client}) async {
  await notifications.cancelForRing(ring.ringId);
  final name = await prefs.name();
  if (ring.test) return AckResult(ackByName: name, alreadyAcked: false);
  final deviceId = await prefs.deviceId();
  const delays = [Duration(seconds: 1), Duration(seconds: 2)];
  for (var attempt = 0; ; attempt++) {
    try {
      return await (client ?? api).ack(ringId: ring.ringId, deviceId: deviceId, name: name);
    } on ApiException catch (e) {
      final retryable = e.statusCode == null || e.statusCode! >= 500 || e.statusCode == 429;
      if (!retryable || attempt >= delays.length) rethrow;
      await Future<void>.delayed(delays[attempt]);
    }
  }
}

/// Foreground FCM handling and registration, in the UI isolate.
class Push {
  /// Opens the alert screen. Set by the app; called for a ring in alarm mode while the app is in
  /// the foreground, where Android shows only a heads-up instead of the full-screen intent.
  void Function(RingPayload ring)? onAlarm;

  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    FirebaseMessaging.onMessage.listen((message) async {
      final event = await handlePushData(message.data);
      if (event == null) return;
      _events.add(event);
      if (event is RingEvent && await prefs.mode() == AlertMode.alarm) onAlarm?.call(event.ring);
    });
    // FR-50: re-register whenever FCM rotates the token.
    FirebaseMessaging.instance.onTokenRefresh.listen((token) => register(token: token).ignore());
  }

  /// `POST /devices` with the current token, name and mode. Called on every start, on token
  /// refresh and when the name or mode changes (design §5.3). Does nothing before onboarding.
  Future<void> register({String? token, bool force = false}) async {
    if (!force && !await prefs.onboarded()) return;
    final fcmToken = token ?? await FirebaseMessaging.instance.getToken();
    if (fcmToken == null) throw ApiException('No FCM token yet. Check the internet connection.');
    final info = await PackageInfo.fromPlatform();
    await api.registerDevice(
      deviceId: await prefs.deviceId(),
      token: fcmToken,
      name: await prefs.name(),
      mode: await prefs.mode(),
      appVersion: info.version,
    );
    debugPrint('registered with FCM token ${fcmToken.substring(0, 12)}…');
  }

  /// Settings → Unregister: `DELETE /devices/{deviceId}`, drop the FCM token, clear prefs.
  Future<void> unregister() async {
    await api.unregister(await prefs.deviceId());
    try {
      await FirebaseMessaging.instance.deleteToken();
    } on Object catch (e) {
      debugPrint('deleteToken failed: $e');
    }
    await prefs.clear();
  }
}

final push = Push();
