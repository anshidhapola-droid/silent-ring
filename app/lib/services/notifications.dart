import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';

/// Notification channels and ring notifications (design §5.5, FR-43, FR-44).
///
/// Used from both the UI isolate and the FCM background isolate, so everything here works without
/// any UI.

/// `_v2` since the 7 s ring (FR-43): Android channels can't change sound or vibration once
/// created, so the alarm moved to a new channel and the old one is deleted.
const alarmChannelId = 'doorbell_alarm_v2';
const _legacyAlarmChannelId = 'doorbell_alarm';
const normalChannelId = 'doorbell_normal';

/// Action ID of the "I've seen it" button on ring notifications.
const ackActionId = 'ack';

/// How long the alarm rings before going quiet (FR-43). The sound file and the vibration pattern
/// are both this long, and the alert screen stops its vibration after it.
const alarmRingDuration = Duration(seconds: 7);

/// The alarm vibration pattern (ms off/on), 6.5 s in total so it ends within [alarmRingDuration].
final alarmVibration = Int64List.fromList([0, 1000, 500, 1000, 500, 1000, 500, 1000, 500, 1000]);

/// What a ring notification carries back to the app when it's tapped, or when its full-screen
/// intent fires.
class RingPayload {
  const RingPayload({required this.ringId, required this.ts, this.test = false});

  final String ringId;

  /// When the doorbell rang (the push's `ts`).
  final DateTime ts;

  /// A local test alert from Settings, which is never acknowledged to the backend.
  final bool test;

  String encode() => jsonEncode({'ringId': ringId, 'ts': ts.toUtc().toIso8601String(), 'test': test});

  static RingPayload? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return RingPayload(
        ringId: json['ringId'] as String,
        ts: DateTime.tryParse(json['ts'] as String? ?? '') ?? DateTime.now(),
        test: json['test'] as bool? ?? false,
      );
    } on Object {
      return null;
    }
  }
}

/// A stable notification ID for a ring (32-bit FNV-1a, made non-negative), so an `ack` push can
/// cancel exactly that notification from any isolate (design §5.4).
int notificationIdFor(String ringId) {
  var hash = 0x811c9dc5;
  for (final unit in ringId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

class Notifications {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static const _alarmChannel = AndroidNotificationChannel(
    alarmChannelId,
    'Doorbell alarm',
    description: 'Full-screen alarm that rings loudly for 7 seconds when the doorbell rings',
    importance: Importance.max,
    bypassDnd: true,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('doorbell_alarm_7s'),
    audioAttributesUsage: AudioAttributesUsage.alarm,
    enableVibration: true,
  );

  static const _normalChannel = AndroidNotificationChannel(
    normalChannelId,
    'Doorbell notification',
    description: 'A normal notification when the doorbell rings',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
  );

  /// Initialises the plugin and creates both channels. Safe to call in every isolate.
  ///
  /// [onResponse] runs in this isolate when a notification or its action is tapped while the app
  /// is running. [onBackgroundResponse] must be a top-level `@pragma('vm:entry-point')` function;
  /// it runs in a background isolate for actions that don't open the app.
  Future<void> init({
    DidReceiveNotificationResponseCallback? onResponse,
    DidReceiveBackgroundNotificationResponseCallback? onBackgroundResponse,
  }) async {
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_notification')),
      onDidReceiveNotificationResponse: onResponse,
      onDidReceiveBackgroundNotificationResponse: onBackgroundResponse,
    );
    await ensureChannels();
  }

  /// Creates both channels, or updates an existing one. Android only honours the alarm channel's
  /// DND bypass once the app has DND access, so this runs again right after that's granted.
  Future<void> ensureChannels() async {
    final android = _android;
    if (android == null) return;
    // The 60 s looping channel from before the 7 s ring. Deleting a missing channel is a no-op.
    await android.deleteNotificationChannel(channelId: _legacyAlarmChannelId);
    // The channel's vibration pattern can't be set in a const constructor.
    await android.createNotificationChannel(
      AndroidNotificationChannel(
        _alarmChannel.id,
        _alarmChannel.name,
        description: _alarmChannel.description,
        importance: _alarmChannel.importance,
        bypassDnd: _alarmChannel.bypassDnd,
        playSound: _alarmChannel.playSound,
        sound: _alarmChannel.sound,
        audioAttributesUsage: _alarmChannel.audioAttributesUsage,
        enableVibration: true,
        vibrationPattern: alarmVibration,
      ),
    );
    await android.createNotificationChannel(_normalChannel);
  }

  /// The ring that launched the app from a cold start, if it was a ring notification.
  Future<NotificationResponse?> launchResponse() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse;
  }

  /// Full alarm (FR-43): full-screen intent over the lock screen, alarm-volume sound and vibration
  /// for 7 s (played once, not insistent), then silent. The notification stays up until it's
  /// acknowledged, or for 60 s.
  Future<void> showRingAlarm(RingPayload ring) {
    final details = AndroidNotificationDetails(
      _alarmChannel.id,
      _alarmChannel.name,
      channelDescription: _alarmChannel.description,
      icon: 'ic_notification',
      color: const Color(0xFFD84315),
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      fullScreenIntent: true,
      visibility: NotificationVisibility.public,
      channelBypassDnd: true,
      audioAttributesUsage: AudioAttributesUsage.alarm,
      sound: _alarmChannel.sound,
      enableVibration: true,
      vibrationPattern: alarmVibration,
      timeoutAfter: 60000,
      autoCancel: false,
      ongoing: true,
      when: ring.ts.millisecondsSinceEpoch,
      actions: const [AndroidNotificationAction(ackActionId, "I've seen it")],
    );
    return _plugin.show(
      id: notificationIdFor(ring.ringId),
      title: 'Someone is at the door',
      body: 'The doorbell rang at ${_time(ring.ts)}',
      notificationDetails: NotificationDetails(android: details),
      payload: ring.encode(),
    );
  }

  /// Normal notification (FR-44): "Doorbell rang", with "I've seen it" and "Open" actions.
  Future<void> showRingNormal(RingPayload ring) {
    final details = AndroidNotificationDetails(
      _normalChannel.id,
      _normalChannel.name,
      channelDescription: _normalChannel.description,
      icon: 'ic_notification',
      color: const Color(0xFF0D47A1),
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.event,
      visibility: NotificationVisibility.public,
      timeoutAfter: 10 * 60 * 1000,
      when: ring.ts.millisecondsSinceEpoch,
      actions: const [
        AndroidNotificationAction(ackActionId, "I've seen it"),
        AndroidNotificationAction('open', 'Open', showsUserInterface: true),
      ],
    );
    return _plugin.show(
      id: notificationIdFor(ring.ringId),
      title: 'Doorbell rang',
      body: 'Someone is at the door · ${_time(ring.ts)}',
      notificationDetails: NotificationDetails(android: details),
      payload: ring.encode(),
    );
  }

  /// Removes the ring's notification, which also stops the alarm sound (design §5.4).
  Future<void> cancelForRing(String ringId) => _plugin.cancel(id: notificationIdFor(ringId));

  static String _time(DateTime ts) => DateFormat.jm().format(ts.toLocal());
}

final notifications = Notifications();
