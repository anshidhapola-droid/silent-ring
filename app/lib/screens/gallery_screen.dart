import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/notifications.dart';
import '../services/permissions.dart';
import '../theme.dart';
import '../widgets/ring_card.dart';
import '../widgets/ripple_bell.dart';
import '../widgets/status_card.dart';
import 'alert_screen.dart';

/// Debug-only gallery of the Calm Care widgets (T4.1a), to compare against the prototype's
/// Calm Care tab at font scale 1.0 and 2.0.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  double _scale = 1.0;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rings = [
      Ring(ringId: 'a', createdAt: now.subtract(const Duration(seconds: 20)), status: 'ringing'),
      Ring(
        ringId: 'b',
        createdAt: now.subtract(const Duration(hours: 2)),
        status: 'acked',
        ackByName: 'Grandma',
        ackAt: now.subtract(const Duration(hours: 2)),
      ),
      Ring(ringId: 'c', createdAt: now.subtract(const Duration(days: 1)), status: 'ringing'),
    ];
    const missing = [
      CheckItem(id: CheckId.battery, title: 'Battery: Unrestricted', description: '', done: false, required: true),
      CheckItem(id: CheckId.dnd, title: 'Do Not Disturb override', description: '', done: false, required: true),
    ];
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(_scale)),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Widget gallery'),
          actions: [
            TextButton(
              onPressed: () => setState(() => _scale = _scale == 1.0 ? 2.0 : 1.0),
              child: Text('${_scale}x'),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const StatusCard(missing: []),
            const SizedBox(height: 10),
            StatusCard(missing: missing, onFix: (_) {}),
            const SizedBox(height: 10),
            const StatusCard(
              missing: [
                CheckItem(id: CheckId.fullScreen, title: 'Full-screen alerts', description: '', done: false, required: true),
              ],
            ),
            const SizedBox(height: 20),
            for (final r in rings) ...[RingCard(ring: r, now: now), const SizedBox(height: 10)],
            const SizedBox(height: 10),
            Container(
              height: 220,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: kAlertGradient),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Center(child: RippleBell()),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(_scale)),
                    child: AlertScreen(
                      ring: RingPayload(ringId: 'gallery', ts: DateTime.now(), test: true),
                      vibrate: false,
                    ),
                  ),
                ),
              ),
              child: const Text('Open alert screen'),
            ),
          ],
        ),
      ),
    );
  }
}
