import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:silent_ring/screens/alert_screen.dart';
import 'package:silent_ring/services/api.dart';
import 'package:silent_ring/services/notifications.dart';
import 'package:silent_ring/services/permissions.dart';
import 'package:silent_ring/theme.dart';
import 'package:silent_ring/widgets/ring_card.dart';
import 'package:silent_ring/widgets/status_card.dart';
import 'package:silent_ring/widgets/status_pill.dart';

/// Phone sizes to check: a small 360×640 phone and a typical 412×915 Samsung.
const sizes = [Size(360, 640), Size(412, 915)];
const scales = [1.0, 2.0];

Future<void> pumpAt(WidgetTester tester, Widget child, {required Size size, required double scale, bool disableAnimations = false}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale), disableAnimations: disableAnimations),
        child: child,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  group('AlertScreen (T4.9, NFR-10)', () {
    for (final size in sizes) {
      for (final scale in scales) {
        testWidgets('no overflow at ${size.width.toInt()}x${size.height.toInt()}, font scale $scale', (tester) async {
          await pumpAt(
            tester,
            AlertScreen(ring: RingPayload(ringId: 'r1', ts: DateTime.now(), test: true), vibrate: false),
            size: size,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
          expect(find.text('Someone is at\nthe door'), findsOneWidget);
          expect(find.text("✓ I've seen it"), findsOneWidget);
          // The button is the 88 dp pill (NFR-10 asks for at least 72 dp).
          final button = tester.getSize(find.byType(FilledButton));
          expect(button.height, 88);
          expect(button.width, greaterThan(size.width - 60));
          await tester.pumpWidget(const SizedBox());
        });
      }
    }

    testWidgets('title is 48 / weight 900, white', (tester) async {
      await pumpAt(
        tester,
        AlertScreen(ring: RingPayload(ringId: 'r1', ts: DateTime.now(), test: true), vibrate: false),
        size: sizes.last,
        scale: 1.0,
      );
      final title = tester.widget<Text>(find.text('Someone is at\nthe door'));
      expect(title.style!.fontSize, 48);
      expect(title.style!.fontWeight, FontWeight.w900);
      expect(title.style!.color, Colors.white);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('respects "Remove animations": nothing keeps animating', (tester) async {
      await pumpAt(
        tester,
        AlertScreen(ring: RingPayload(ringId: 'r1', ts: DateTime.now(), test: true), vibrate: false),
        size: sizes.last,
        scale: 1.0,
        disableAnimations: true,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Home widgets at large font sizes', () {
    final now = DateTime(2026, 10, 3, 18, 0);
    final rings = [
      Ring(ringId: 'a', createdAt: now.subtract(const Duration(seconds: 20)), status: 'ringing'),
      Ring(
        ringId: 'b',
        createdAt: now.subtract(const Duration(hours: 2)),
        status: 'acked',
        ackByName: 'Grandma Lakshmi',
        ackAt: now.subtract(const Duration(hours: 2)),
      ),
      Ring(ringId: 'c', createdAt: now.subtract(const Duration(days: 1)), status: 'ringing'),
    ];
    const missing = [
      CheckItem(id: CheckId.battery, title: 'Battery: Unrestricted', description: '', done: false, required: true),
      CheckItem(id: CheckId.dnd, title: 'Do Not Disturb override', description: '', done: false, required: true),
    ];

    for (final scale in scales) {
      testWidgets('status cards and ring cards fit at font scale $scale', (tester) async {
        await pumpAt(
          tester,
          Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                const StatusCard(missing: []),
                StatusCard(missing: missing, onFix: (_) {}),
                for (final r in rings) RingCard(ring: r, now: now),
              ],
            ),
          ),
          size: sizes.first,
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(find.text('All set'), findsOneWidget);
        expect(find.text('Almost ready'), findsOneWidget);
      });
    }
  });

  group('StatusPill.forRing', () {
    final now = DateTime.utc(2026, 10, 3, 12);
    test('acked shows ✓ and the name', () {
      final pill = StatusPill.forRing(
        Ring(ringId: 'a', createdAt: now, status: 'acked', ackByName: 'Grandma'),
        now: now,
      );
      expect(pill.label, '✓ Grandma');
      expect(pill.foreground, kSuccess);
    });

    test('unacknowledged within 60 s is Ringing…, after that Not seen', () {
      final ring = Ring(ringId: 'a', createdAt: now, status: 'ringing');
      expect(StatusPill.forRing(ring, now: now.add(const Duration(seconds: 59))).label, 'Ringing…');
      expect(StatusPill.forRing(ring, now: now.add(const Duration(seconds: 61))).label, 'Not seen');
    });
  });

  test('dayLabel', () {
    final now = DateTime(2026, 10, 3, 9);
    expect(dayLabel(DateTime(2026, 10, 3, 8), now), 'Today');
    expect(dayLabel(DateTime(2026, 10, 2, 23), now), 'Yesterday');
    expect(dayLabel(DateTime(2026, 9, 29, 12), now), 'Tuesday');
    expect(dayLabel(DateTime(2026, 9, 1, 12), now), 'Sep 1, 2026');
  });
}
