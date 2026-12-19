# Silent Ring app (Android)

Flutter, Android only, package `com.silentring.app`. Design: `docs/design.md` §5; UI: Calm Care (§5.9).

## Before the first build

1. Copy `google-services.json` (from `docs/firebase-setup.md`) to `android/app/google-services.json`. It's git-ignored. Without it the APK still builds, but the app opens on a "needs setting up" screen.
2. Copy `lib/app_secrets.example.dart` to `lib/app_secrets.dart` and fill in the API URL and the app key (SSM `/silent-ring/app-key`). It's git-ignored. `--dart-define=API_BASE_URL=...` / `APP_KEY=...` override it for one build.

## Commands

| What | Command |
|------|---------|
| Tests | `flutter test` |
| Lint | `flutter analyze` |
| Run on a phone/emulator | `flutter run` |
| Release APK | `powershell -ExecutionPolicy Bypass -File ..\scripts\build-apk.ps1` or just `flutter build apk --release`. Or run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once, then `..\scripts\build-apk.ps1`. |
| Alarm sound | `py -3.13 ..\scripts\make_alarm_sound.py` regenerates `android/app/src/main/res/raw/doorbell_alarm_7s.wav` |

## Layout

```
lib/
  main.dart            Firebase init, background handler registration, initial route
  config.dart          API_BASE_URL, APP_KEY (from app_secrets.dart, git-ignored; --dart-define overrides)
  router.dart          /onboarding, /home, /alert, /settings, /gallery (debug)
  theme.dart           Calm Care colours, Nunito text styles, SilentRingColors extension
  services/            api, push, notifications, prefs, permissions
  screens/             onboarding, home, alert, settings, gallery (debug only)
  widgets/             ripple_bell, status_pill, ring_card, status_card, permission_checklist
android/app/src/main/
  AndroidManifest.xml  permissions incl. USE_FULL_SCREEN_INTENT; showWhenLocked / turnScreenOn
  kotlin/.../MainActivity.kt   channel com.silentring.app/system: canUseFullScreenIntent, settings openers
  res/raw/doorbell_alarm_7s.wav  7 s alarm chime (played once)
```
