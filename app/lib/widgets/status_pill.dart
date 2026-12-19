import 'package:flutter/material.dart';

import '../services/api.dart';
import '../theme.dart';

/// A fully rounded status label: "✓ Grandma", "Not seen" or "Ringing…" (design §5.9).
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.foreground, required this.background});

  /// The pill for a ring. A ring that is still unacknowledged within a minute of ringing (the
  /// alarm's 60 s timeout) is "Ringing…"; after that it's "Not seen".
  factory StatusPill.forRing(Ring ring, {DateTime? now}) {
    if (ring.isAcked) {
      return StatusPill(
        label: '✓ ${ring.ackByName ?? 'Seen'}',
        foreground: kSuccess,
        background: kSuccessContainer,
      );
    }
    final age = (now ?? DateTime.now()).difference(ring.createdAt);
    if (age < const Duration(seconds: 60)) {
      return const StatusPill(label: 'Ringing…', foreground: kWarning, background: kWarningContainer);
    }
    return const StatusPill(label: 'Not seen', foreground: kError, background: kErrorContainer);
  }

  final String label;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Text(
        label,
        style: AppText.pill.copyWith(color: foreground),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
