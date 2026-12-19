import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// How this phone presents a ring (FR-42).
enum AlertMode {
  /// Full-screen alarm over the lock screen (FR-43).
  alarm,

  /// A standard high-priority notification (FR-44).
  normal;

  static AlertMode parse(String? value) =>
      AlertMode.values.firstWhere((m) => m.name == value, orElse: () => AlertMode.alarm);
}

/// Typed wrapper over shared_preferences (design §5.2).
///
/// Uses [SharedPreferencesAsync], which reads from the platform every time, so the FCM background
/// isolate always sees the mode the user last chose in the UI isolate.
class Prefs {
  Prefs([SharedPreferencesAsync? store]) : _store = store ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _store;

  static const _deviceId = 'deviceId';
  static const _name = 'name';
  static const _mode = 'mode';
  static const _onboarded = 'onboarded';
  static const _sleepingAppsDone = 'sleepingAppsDone';

  /// The phone's UUID v4, created on first use (design §5.3).
  Future<String> deviceId() async {
    final existing = await _store.getString(_deviceId);
    if (existing != null) return existing;
    final id = const Uuid().v4();
    await _store.setString(_deviceId, id);
    return id;
  }

  Future<String> name() async => await _store.getString(_name) ?? '';
  Future<void> setName(String value) => _store.setString(_name, value.trim());

  Future<AlertMode> mode() async => AlertMode.parse(await _store.getString(_mode));
  Future<void> setMode(AlertMode value) => _store.setString(_mode, value.name);

  Future<bool> onboarded() async => await _store.getBool(_onboarded) ?? false;
  Future<void> setOnboarded(bool value) => _store.setBool(_onboarded, value);

  /// Samsung "Sleeping apps" can't be detected, so the user ticks it by hand (design §5.8).
  Future<bool> sleepingAppsDone() async => await _store.getBool(_sleepingAppsDone) ?? false;
  Future<void> setSleepingAppsDone(bool value) => _store.setBool(_sleepingAppsDone, value);

  /// Unregister (design §5.3): forget everything, including the device ID.
  Future<void> clear() => _store.clear();
}

final prefs = Prefs();
