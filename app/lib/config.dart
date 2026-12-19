/// App configuration (design §5.1).
///
/// The API URL and app key come from `lib/app_secrets.dart`, which is git-ignored (CLAUDE.md,
/// NFR-06); copy `app_secrets.example.dart` to create it. A `--dart-define` overrides either one:
///
///     flutter build apk --release --dart-define=APP_KEY=<other key>
library;

import 'app_secrets.dart';

const String apiBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: kApiBaseUrl);
const String appKey = String.fromEnvironment('APP_KEY', defaultValue: kAppKey);

/// False when no URL or key is configured; the app then shows a setup error.
bool get isConfigured => apiBaseUrl.isNotEmpty && appKey.isNotEmpty && !appKey.startsWith('<');
