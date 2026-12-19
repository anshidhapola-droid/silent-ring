import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../router.dart';
import '../services/api.dart';
import '../services/notifications.dart';
import '../services/permissions.dart';
import '../services/prefs.dart';
import '../services/push.dart';
import '../theme.dart';
import '../widgets/permission_checklist.dart';

/// Name and mode, test alert, phone setup, version, unregister (FR-51, design §5.9).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _nameController = TextEditingController();
  final _status = SetupStatus(AlertMode.alarm);
  AlertMode _mode = AlertMode.alarm;
  String _savedName = '';
  String _version = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final name = await prefs.name();
    final mode = await prefs.mode();
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() {
      _savedName = name;
      _nameController.text = name;
      _mode = mode;
      _version = '${info.version} (${info.buildNumber})';
    });
    _status.mode = mode;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _status.dispose();
    super.dispose();
  }

  void _toast(String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message, style: AppText.body.copyWith(color: Colors.white))));

  /// Saves the change, then re-registers so the backend has the new name or mode (design §5.3).
  Future<void> _save({String? name, AlertMode? mode}) async {
    setState(() => _busy = true);
    try {
      if (name != null) await prefs.setName(name);
      if (mode != null) await prefs.setMode(mode);
      await push.register();
      if (name != null) _savedName = name;
      _toast('Saved');
    } on Object catch (e) {
      _toast(e is ApiException ? "Saved on this phone, but couldn't update the server: $e" : 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setMode(AlertMode mode) async {
    setState(() => _mode = mode);
    _status.mode = mode;
    await _save(mode: mode);
  }

  /// A local alert without the cloud (FR-51). Sent after a short delay, so there's time to lock
  /// the phone and see the real full-screen alarm.
  Future<void> _sendTest() async {
    if (_mode == AlertMode.alarm && !await permissions.canUseFullScreenIntent()) {
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Full-screen alerts are off', style: AppText.cardTitle),
          content: Text(
            'The test will only show a small notification, and you may miss the doorbell. Turn on Full-screen alerts first.',
            style: AppText.body,
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Fix now')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Send anyway')),
          ],
        ),
      );
      if (go == null) return;
      if (!go) {
        await _status.fix(CheckId.fullScreen);
        return;
      }
    }
    _toast('Test alert in 5 seconds. Lock the phone now to see the full-screen alarm.');
    await Future<void>.delayed(const Duration(seconds: 5));
    final ring = RingPayload(ringId: 'test-${DateTime.now().millisecondsSinceEpoch}', ts: DateTime.now(), test: true);
    if (_mode == AlertMode.alarm) {
      await notifications.showRingAlarm(ring);
      // If the phone is unlocked and in use, Android shows a heads-up instead, so open the screen.
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) openAlert(ring);
    } else {
      await notifications.showRingNormal(ring);
    }
  }

  Future<void> _unregister() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Unregister this phone?', style: AppText.cardTitle),
        content: Text('It will stop getting doorbell alerts until you set it up again.', style: AppText.body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: kError),
            child: const Text('Unregister'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _busy = true);
    try {
      await push.unregister();
      if (!mounted) return;
      unawaited(Navigator.of(context).pushNamedAndRemoveUntil(Routes.onboarding, (_) => false));
    } on Object catch (e) {
      _toast("Couldn't unregister: $e");
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), toolbarHeight: 60),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
          children: [
            if (_busy) const LinearProgressIndicator(),
            _Group(
              title: 'You',
              children: [
                TextField(
                  controller: _nameController,
                  maxLength: 30,
                  textCapitalization: TextCapitalization.words,
                  style: AppText.itemTitle,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _saveName(),
                ),
                if (_nameController.text.trim() != _savedName)
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _nameController.text.trim().isEmpty ? null : _saveName,
                      child: const Text('Save name'),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AlertMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: AlertMode.alarm, label: Text('Full alarm')),
                      ButtonSegment(value: AlertMode.normal, label: Text('Normal')),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) => _setMode(s.first),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _sendTest, child: const Text('🔔 Send test alert')),
            const SizedBox(height: 16),
            _Group(
              title: 'Phone setup',
              children: [PermissionChecklist(status: _status)],
            ),
            const SizedBox(height: 16),
            _Group(
              title: 'About',
              children: [
                Text('Silent Ring $_version', style: AppText.body),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kError,
                    side: const BorderSide(color: kError, width: 2),
                  ),
                  onPressed: _unregister,
                  child: const Text('Unregister this phone'),
                ),
                if (kDebugMode)
                  TextButton(
                    onPressed: () => Navigator.pushNamed(context, Routes.gallery),
                    child: const Text('Widget gallery (debug)'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _saveName() {
    final name = _nameController.text.trim();
    if (name.isEmpty || name == _savedName) return;
    _save(name: name);
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(24), boxShadow: kCardShadow),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: AppText.cardTitle),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}
