import 'package:flutter/material.dart';

import '../services/permissions.dart';
import '../theme.dart';

/// Home status card (FR-48, FR-53): teal "🛡 All set", or orange "⚠ Almost ready" listing what's
/// missing, with a Fix button for the first missing item.
class StatusCard extends StatelessWidget {
  const StatusCard({super.key, required this.missing, this.onFix});

  final List<CheckItem> missing;
  final void Function(CheckItem item)? onFix;

  @override
  Widget build(BuildContext context) {
    final ok = missing.isEmpty;
    final fullScreenOff = missing.any((i) => i.id == CheckId.fullScreen);
    final message = ok
        ? "You'll be alerted when the doorbell rings."
        : fullScreenOff
        ? 'Full-screen alerts are off. You may miss the doorbell.'
        : 'Please finish: ${missing.map((i) => i.title).join(', ')}';
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: ok ? kSuccess : kWarning, borderRadius: BorderRadius.circular(24)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(child: Text(ok ? '🛡' : '⚠', style: const TextStyle(fontSize: 34))),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ok ? 'All set' : 'Almost ready', style: AppText.cardTitle.copyWith(color: Colors.white)),
                      const SizedBox(height: 2),
                      Text(message, style: AppText.body.copyWith(color: Colors.white)),
                    ],
                  ),
                ),
              ],
            ),
            if (!ok && onFix != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: kWarning),
                  onPressed: () => onFix!(missing.first),
                  child: Text(fullScreenOff ? 'Fix full-screen alerts' : 'Fix'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
