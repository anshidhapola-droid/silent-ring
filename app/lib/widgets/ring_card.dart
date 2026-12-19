import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/api.dart';
import '../theme.dart';
import 'status_pill.dart';

/// One ring in "Recent visitors": 🔔 time, the day, and a status pill (FR-48, design §5.9).
class RingCard extends StatelessWidget {
  const RingCard({super.key, required this.ring, this.now});

  final Ring ring;

  /// Injectable clock for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final at = ring.createdAt.toLocal();
    final today = now ?? DateTime.now();
    final seen = ring.isAcked && ring.ackAt != null
        ? 'Seen by ${ring.ackByName ?? 'someone'} at ${DateFormat.jm().format(ring.ackAt!.toLocal())}'
        : null;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(20), boxShadow: kCardShadow),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('🔔 ${DateFormat.jm().format(at)}', style: AppText.itemTitle),
                  const SizedBox(height: 2),
                  Text(dayLabel(at, today), style: AppText.caption),
                  if (seen != null) Text(seen, style: AppText.caption),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(child: StatusPill.forRing(ring, now: today)),
          ],
        ),
      ),
    );
  }
}

/// "Today", "Yesterday", a weekday within the last week, else a date.
String dayLabel(DateTime at, DateTime now) {
  final day = DateTime(at.year, at.month, at.day);
  final days = DateTime(now.year, now.month, now.day).difference(day).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return DateFormat.EEEE().format(at);
  return DateFormat.yMMMd().format(at);
}
