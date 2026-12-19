import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:silent_ring/services/notifications.dart';
import 'package:silent_ring/services/prefs.dart';

void main() {
  group('notificationIdFor', () {
    test('is stable, so another isolate can cancel the same notification', () {
      // Pinned: changing the hash would orphan notifications posted by an older build.
      expect(notificationIdFor('01J9ZQ5X6R2B3C4D5E6F7G8H9J'), notificationIdFor('01J9ZQ5X6R2B3C4D5E6F7G8H9J'));
      expect(notificationIdFor(''), 0x811c9dc5 & 0x7fffffff);
    });

    test('is a non-negative 31-bit int and differs between rings', () {
      final a = notificationIdFor('01J9ZQ5X6R2B3C4D5E6F7G8H9J');
      final b = notificationIdFor('01J9ZQ5X6R2B3C4D5E6F7G8H9K');
      expect(a, inInclusiveRange(0, 0x7fffffff));
      expect(b, inInclusiveRange(0, 0x7fffffff));
      expect(a, isNot(b));
    });
  });

  group('RingPayload', () {
    test('round-trips through the notification payload', () {
      final ring = RingPayload(ringId: '01J9ZQ5X6R2B3C4D5E6F7G8H9J', ts: DateTime.utc(2026, 10, 2, 10, 15, 3), test: true);
      final back = RingPayload.decode(ring.encode())!;
      expect(back.ringId, ring.ringId);
      expect(back.ts, ring.ts);
      expect(back.test, isTrue);
    });

    test('decodes garbage or nothing as null', () {
      expect(RingPayload.decode(null), isNull);
      expect(RingPayload.decode(''), isNull);
      expect(RingPayload.decode('not json'), isNull);
      expect(RingPayload.decode('{"ts":"x"}'), isNull);
    });
  });

  group('Prefs', () {
    late Prefs prefs;
    setUp(() {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      prefs = Prefs(SharedPreferencesAsync());
    });

    test('creates a UUID v4 device ID once and keeps it', () async {
      final id = await prefs.deviceId();
      expect(id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(await prefs.deviceId(), id);
    });

    test('defaults: no name, alarm mode, not onboarded', () async {
      expect(await prefs.name(), '');
      expect(await prefs.mode(), AlertMode.alarm);
      expect(await prefs.onboarded(), isFalse);
      expect(await prefs.sleepingAppsDone(), isFalse);
    });

    test('stores name (trimmed), mode and onboarding', () async {
      await prefs.setName('  Grandma ');
      await prefs.setMode(AlertMode.normal);
      await prefs.setOnboarded(true);
      expect(await prefs.name(), 'Grandma');
      expect(await prefs.mode(), AlertMode.normal);
      expect(await prefs.onboarded(), isTrue);
    });

    test('clear forgets everything, including the device ID', () async {
      final id = await prefs.deviceId();
      await prefs.setOnboarded(true);
      await prefs.clear();
      expect(await prefs.onboarded(), isFalse);
      expect(await prefs.deviceId(), isNot(id));
    });
  });

  test('AlertMode.parse falls back to alarm', () {
    expect(AlertMode.parse('normal'), AlertMode.normal);
    expect(AlertMode.parse('alarm'), AlertMode.alarm);
    expect(AlertMode.parse(null), AlertMode.alarm);
    expect(AlertMode.parse('loud'), AlertMode.alarm);
  });
}
