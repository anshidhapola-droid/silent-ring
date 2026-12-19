<#
.SYNOPSIS
  Builds the Silent Ring release APK (task T4.12).

.DESCRIPTION
  The API URL and app key are read from app/lib/app_secrets.dart (git-ignored; copy
  app_secrets.example.dart to create it). Set $env:SILENT_RING_APP_KEY to override the key for one
  build. Needs app/android/app/google-services.json (docs/firebase-setup.md).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\build-apk.ps1
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\scripts\build-apk.ps1 -DebugBuild
#>
param(
  [switch]$DebugBuild
)

$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot '..\app'

if (-not (Test-Path (Join-Path $app 'android\app\google-services.json'))) {
  throw 'app\android\app\google-services.json is missing. Copy it in from your secrets folder first (T4.2).'
}
if (-not (Test-Path (Join-Path $app 'lib\app_secrets.dart'))) {
  throw 'app\lib\app_secrets.dart is missing. Copy app_secrets.example.dart to app_secrets.dart and fill it in.'
}

$flags = @(if ($DebugBuild) { '--debug' } else { '--release' })
if ($env:SILENT_RING_APP_KEY) { $flags += "--dart-define=APP_KEY=$env:SILENT_RING_APP_KEY" }

Push-Location $app
try {
  flutter build apk @flags
  if ($LASTEXITCODE -ne 0) { throw "flutter build failed ($LASTEXITCODE)" }
  $kind = if ($DebugBuild) { 'debug' } else { 'release' }
  $apk = Join-Path $app "build\app\outputs\flutter-apk\app-$kind.apk"
  Write-Host "`nAPK: $apk"
  Write-Host "Install on a USB-connected phone with: adb install -r `"$apk`""
} finally {
  Pop-Location
}
