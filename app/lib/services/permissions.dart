import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

import 'notifications.dart';
import 'prefs.dart';

/// The phone-setup checklist (design §5.8, FR-52, FR-53).

enum CheckId { notifications, fullScreen, battery, sleepingApps, dnd }

class CheckItem {
  const CheckItem({
    required this.id,
    required this.title,
    required this.description,
    required this.done,
    required this.required,
  });

  final CheckId id;
  final String title;
  final String description;
  final bool done;

  /// Required items count as missing on the home status card. Full-screen alerts are also a hard
  /// gate for finishing onboarding in alarm mode (design §5.6.1).
  final bool required;

  bool get missing => required && !done;
}

/// Written instructions for Samsung's "Sleeping apps", which can't be detected (design §5.8).
const sleepingAppsInstructions =
    'Settings → Battery → Background usage limits → remove Silent Ring from '
    '"Sleeping apps" and "Deep sleeping apps". Then turn on "Never sleeping apps" and add Silent Ring.';

/// Status checks and the settings screens that fix them.
class Permissions {
  Permissions([Prefs? store]) : _prefs = store ?? prefs;

  final Prefs _prefs;
  static const _system = MethodChannel('com.silentring.app/system');

  bool? _samsung;

  Future<bool> isSamsung() async {
    try {
      return _samsung ??= ((await _system.invokeMethod<String>('manufacturer')) ?? '').toLowerCase() == 'samsung';
    } on PlatformException {
      return false;
    }
  }

  /// `NotificationManager.canUseFullScreenIntent()` on Android 14+, always true below (§5.6.1).
  Future<bool> canUseFullScreenIntent() async {
    try {
      return await _system.invokeMethod<bool>('canUseFullScreenIntent') ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<List<CheckItem>> check(AlertMode mode) async {
    final alarm = mode == AlertMode.alarm;
    final results = await Future.wait([
      Permission.notification.isGranted,
      canUseFullScreenIntent(),
      Permission.ignoreBatteryOptimizations.isGranted,
      Permission.accessNotificationPolicy.isGranted,
      isSamsung(),
      _prefs.sleepingAppsDone(),
    ]);
    final [notif, fsi, battery, dnd, samsung, sleeping] = results;
    return [
      CheckItem(
        id: CheckId.notifications,
        title: 'Notifications',
        description: 'Allow Silent Ring to show alerts',
        done: notif,
        required: true,
      ),
      CheckItem(
        id: CheckId.fullScreen,
        title: 'Full-screen alerts',
        description: alarm ? 'Show the alert over the lock screen (required)' : 'Optional in Gentle mode',
        done: fsi,
        required: alarm,
      ),
      CheckItem(
        id: CheckId.battery,
        title: 'Battery: Unrestricted',
        description: 'Stop Android pausing the app',
        done: battery,
        required: true,
      ),
      if (samsung)
        CheckItem(
          id: CheckId.sleepingApps,
          title: 'Samsung: not a sleeping app',
          description: 'Settings › Battery › Background usage limits',
          done: sleeping,
          required: true,
        ),
      CheckItem(
        id: CheckId.dnd,
        title: 'Do Not Disturb override',
        description: alarm ? 'Alert even when DND is on' : 'Optional in Gentle mode',
        done: dnd,
        required: alarm,
      ),
    ];
  }

  /// Opens the screen that fixes [id]. The checklist re-checks when the app resumes.
  /// [CheckId.sleepingApps] only opens Settings; the UI asks the user to confirm it by hand.
  Future<void> fix(CheckId id) async {
    switch (id) {
      case CheckId.notifications:
        final status = await Permission.notification.request();
        if (status.isPermanentlyDenied) await openAppSettings();
      case CheckId.fullScreen:
        await _open('openFullScreenIntentSettings');
      case CheckId.battery:
        await Permission.ignoreBatteryOptimizations.request();
      case CheckId.sleepingApps:
        await _open('openSleepingAppsSettings');
      case CheckId.dnd:
        await Permission.accessNotificationPolicy.request();
        await notifications.ensureChannels();
    }
  }

  Future<void> setSleepingAppsDone(bool done) => _prefs.setSleepingAppsDone(done);

  Future<void> _open(String method) async {
    try {
      await _system.invokeMethod<bool>(method);
    } on PlatformException catch (e) {
      debugPrint('$method failed: $e');
    }
  }
}

final permissions = Permissions();

/// Holds the checklist for one screen and re-checks whenever the app returns to the foreground,
/// so it updates as soon as the user comes back from Settings (design §5.6.1).
class SetupStatus extends ChangeNotifier with WidgetsBindingObserver {
  SetupStatus(this._mode, {Permissions? source}) : _permissions = source ?? permissions {
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  final Permissions _permissions;
  AlertMode _mode;
  List<CheckItem> items = const [];
  bool loaded = false;
  bool _disposed = false;

  AlertMode get mode => _mode;
  set mode(AlertMode value) {
    if (value == _mode) return;
    _mode = value;
    refresh();
  }

  List<CheckItem> get missing => items.where((i) => i.missing).toList();
  int get doneCount => items.where((i) => i.done).length;
  bool get fullScreenOk => items.any((i) => i.id == CheckId.fullScreen && i.done);

  Future<void> refresh() async {
    final result = await _permissions.check(_mode);
    if (_disposed) return;
    items = result;
    loaded = true;
    notifyListeners();
  }

  Future<void> fix(CheckId id) async {
    await _permissions.fix(id);
    await refresh();
  }

  Future<void> setSleepingAppsDone(bool done) async {
    await _permissions.setSleepingAppsDone(done);
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
