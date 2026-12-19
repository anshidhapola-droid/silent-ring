import 'package:flutter/material.dart';

import '../services/permissions.dart';
import '../services/prefs.dart';
import '../theme.dart';

/// The phone-setup checklist with a Fix button per item (FR-52, design §5.8). Used by onboarding
/// and settings. [status] re-checks itself when the app resumes.
class PermissionChecklist extends StatelessWidget {
  const PermissionChecklist({super.key, required this.status, this.showProgress = false});

  final SetupStatus status;

  /// Onboarding shows an n/total progress ring above the list.
  final bool showProgress;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: status,
      builder: (context, _) {
        if (!status.loaded) {
          return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
        }
        final total = status.items.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showProgress) ...[
              _Progress(done: status.doneCount, total: total),
              const SizedBox(height: 16),
            ],
            for (final item in status.items) ...[
              _CheckRow(item: item, mode: status.mode, onFix: () => _fix(context, item)),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
  }

  Future<void> _fix(BuildContext context, CheckItem item) async {
    if (item.id != CheckId.sleepingApps) {
      await status.fix(item.id);
      return;
    }
    if (item.done) {
      await status.setSleepingAppsDone(false);
      return;
    }
    final done = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Samsung sleeping apps', style: AppText.cardTitle),
        content: Text(sleepingAppsInstructions, style: AppText.body),
        actions: [
          TextButton(onPressed: () => status.fix(CheckId.sleepingApps), child: const Text('Open settings')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text("I've done it")),
        ],
      ),
    );
    if (done ?? false) await status.setSleepingAppsDone(true);
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox.square(
          dimension: 64,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox.expand(
                child: CircularProgressIndicator(
                  value: total == 0 ? 0 : done / total,
                  strokeWidth: 6,
                  backgroundColor: kSuccessContainer,
                  color: kSuccess,
                ),
              ),
              FittedBox(child: Text('$done/$total', style: AppText.pill)),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            done == total ? 'Everything is set up' : 'Tap Fix on each item',
            style: AppText.body,
          ),
        ),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.item, required this.mode, required this.onFix});

  final CheckItem item;
  final AlertMode mode;
  final VoidCallback onFix;

  @override
  Widget build(BuildContext context) {
    final hardGate = item.id == CheckId.fullScreen && mode == AlertMode.alarm;
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(20), boxShadow: kCardShadow),
        child: Row(
          children: [
            ExcludeSemantics(child: Text(item.done ? '✅' : (item.required ? '⚠️' : '➖'), style: const TextStyle(fontSize: 24))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(item.title, style: AppText.body.copyWith(fontSize: 17, fontWeight: FontWeight.w800)),
                      if (hardGate && !item.done)
                        Text('Required', style: AppText.pill.copyWith(fontSize: 13, color: kError)),
                    ],
                  ),
                  Text(item.description, style: AppText.caption.copyWith(fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (item.done && item.id != CheckId.sleepingApps)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('Done', style: AppText.pill.copyWith(color: kSuccess)),
              )
            else
              TextButton(
                onPressed: onFix,
                child: Text(item.done ? 'Done' : 'Fix', style: TextStyle(color: item.done ? kSuccess : kPrimary)),
              ),
          ],
        ),
      ),
    );
  }
}
