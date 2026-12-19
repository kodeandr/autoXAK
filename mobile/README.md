# AutoXAK Mobile — Cockpit Telemetry & Safety Analysis

**Status:** Stage D — release polish: branded identity, release log hygiene (152-ФЗ), dead-code cleanup, field-test protocol ready.

## Architecture Overview

```
┌────────────────────────────────────────────────────────────────┐
│                   100% Cross-Platform Dart                     │
│  (Shared business logic, UI, offline sync, sensor orchestration) │
└─────────────────┬──────────────────────────────────────────────┘
                  │
        ┌─────────┴─────────┐
        │                   │
    ┌───▼────┐          ┌──▼────┐
    │ Android│          │  iOS  │
    │  5%    │          │  5%   │
    │Kotlin  │          │ Swift │
    │Native  │          │Native │
    └────────┘          └───────┘

✓ ForegroundService      ✓ CoreLocation (MotionActivity, GPS)
✓ BroadcastReceiver      ✓ CoreMotion (Accelerometer, Gyroscope)
✓ LocationManager        ✓ BackgroundModes (location, motion)
✓ SensorManager          ✓ Permissions (Always + Battery exceptions)
  (Accel, Gyro, Compass)
```

**Core Modules:**
- **Auth** — Guest → Login/Register → JWT Bearer token + 429 rate-limit backoff
- **Offline Sync** — SQLite dual buffer (**50 Hz motion + 1 Hz GPS**), immutable chunks, server idempotence (trip_id hash)
- **Recordings** — v2 Chunked API (`/api/v2/trips/*`), vehicle profile, GPS + motion fusion
- **Analytics** — v1 Dashboard + history (`/api/v1/users/*`), period summaries, trip snapshots
- **Crash Recovery** — 12h stale-trip finalization, duplicate detection via chunk hash
- **Persistent Notification** — Always-on HUD, offline queue badge, real-time sensor telemetry
- **Contract Testing** — DTO roundtrip + schema validation tests vs the OpenAPI schema

---

## Getting Started

### Prerequisites

- Flutter SDK 3.24+
- Dart 3.5+
- Android SDK 37+ (for Gradle compileSdk)
- Xcode 15+ (macOS, for iOS builds)
- Node.js 18+ (for backend API in parallel)

### Environment Setup

**Windows / Non-ASCII Path Workaround:**

If your Flutter project path contains non-ASCII characters (Cyrillic, Chinese, etc.), add to `android/gradle.properties`:

```properties
android.overridePathCheck=true
```

This is already applied in this repository.

---

## Development Workflow

### 1. Install & Run Dev Build (Simulator Enabled)

```bash
cd C:\src\autoXAK\mobile
flutter pub get
flutter run                           # Hot reload on dev flavor
# or
flutter run --debug                   # Explicit debug build
```

**Dev Flavor Defaults:**
- API endpoint: `http://localhost:8000` (or `http://192.168.1.X:8000` over LAN)
- Simulator detection: **enabled** (SensorRecording uses mocked data)
- Logging: **verbose** (all API requests, sync transitions, crash recovery)

### 2. Run Full Test Suite

```bash
flutter test                          # 213 tests: contract, pipeline, widget & unit
flutter test --coverage               # Generates coverage/lcov.info
```

**Test Breakdown:**
- **Contract Tests (52):** Auth, v2 Recordings, v1 Analytics — verify DTO serialization vs OpenAPI schema
- **Widget Tests (28):** Auth page, dashboard, history, trip summary, active HUD, app smoke test
- **Unit Tests (22):** Auth repository, offline sync engine, crash recovery, sensor models

### 3. Code Quality Check

```bash
flutter analyze --fatal-infos         # Must exit 0 — no warnings allowed
# Output: "No issues found! (ran in X.Xs)"
```

---

## Production Build & Deployment

### Android APK

#### Dev Flavor (Debug, Simulator Enabled)

```bash
cd C:\src\autoXAK\mobile
flutter build apk --debug
# Output: build/app/outputs/flutter-apk/app-debug.apk
# Size: ~176 MB
```

#### Production Flavor (Release, Prod API)

```bash
flutter build apk \
  --dart-define=FLAVOR=prod \
  --release \
  --obfuscate \
  --split-debug-info=build/debug-info
# Output: build/app/outputs/flutter-apk/app-release.apk
# API endpoint: https://autoxak.ru
# Simulator detection: disabled
# Logging: minimal (errors only)
```

**Post-Build Verification:**
- Verify APK size (should be <200 MB, compressed)
- Check permissions in `AndroidManifest.xml` (Location, Foreground Service)
- Validate Kotlin compatibility (SDK 37, Android 12+)

### iOS (Cloud Build via Codemagic or macOS Runner)

Since iOS code signing is non-trivial on Windows, use:

1. **GitHub Actions macOS Runner** (free for public repos):
   ```yaml
   - uses: actions/setup-python@v5
   - run: brew install flutter
   - run: cd mobile && flutter build ios --release
   - uses: fastlane-community/fastlane-action@v3
     with:
       lane: build_adhoc
   ```

2. **Codemagic Cloud** (native Flutter CI):
   - Connect repo, select `mobile/pubspec.yaml`
   - Configure code signing (Apple certificate, provisioning profile)
   - Push to TestFlight or App Store

**Command (local macOS only):**
```bash
flutter build ipa --release
# Output: build/ios/ipa/*.ipa
# Use Transporter or Xcode to upload to TestFlight
```

---

## Configuration & Flavors

### Env Vars & Dart Defines

| Variable       | Dev Default                | Prod Value       | Usage                         |
|---|---|---|---|
| `FLAVOR`       | `dev` (implicit)           | `prod`           | API endpoint, simulator mode  |
| `API_HOST`     | `http://localhost:8000`   | `https://autoxak.ru` (via `--dart-define=FLAVOR=prod`) | Backend API base URL   |
| `DEVICE_ID`    | Generated on first run     | Persisted in keychain | Device fingerprint for idempotence |

### Android Native Config

- **compileSdk / targetSdk:** 37 (API level 37, Android 13+)
- **minSdk:** 24 (Android 7.0, 2016+)
- **ForegroundService:** Kotlin, runs always during trip recording
- **Permissions:**
  - `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION` (GPS + fallback)
  - `ACCESS_BACKGROUND_LOCATION` (recording with the screen locked)
  - `ACTIVITY_RECOGNITION` (motion activity)
  - `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_LOCATION` (persistent notification)
  - `HIGH_SAMPLING_RATE_SENSORS` (50 Hz IMU)
  - `POST_NOTIFICATIONS`, `WAKE_LOCK`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
  - `INTERNET`

No calendar, contacts, body-sensor or storage permissions are declared.

### iOS Native Config

- **Deployment Target:** iOS 12.0+
- **Swift & Objective-C interop:** Enabled (bridging headers in `ios/Runner`)
- **Background Modes:**
  - `location` — continuous GPS updates
  - `motion` — MotionActivity always-on
- **Permissions (Info.plist):**
  - `NSLocationWhenInUseUsageDescription` — in-trip permission prompt
  - `NSLocationAlwaysAndWhenInUseUsageDescription` — persistent background location
  - `NSMotionUsageDescription` — accelerometer and gyroscope access

> The app requests **no calendar, contacts, health or body-sensor access**.

---

## Windows Development Setup (ASCII Junction Workaround)

Since the actual working directory has Cyrillic characters, Windows Gradle + Kotlin can fail on non-ASCII paths. The repo is *symlinked* to `C:\src\autoXAK\mobile` via an ASCII-safe junction:

```bash
# One-time setup (run as Admin in PowerShell):
mklink /J "C:\src\autoXAK" "C:\Users\Денис\Documents\Python_projects\autoXAK"
```

Verify:
```bash
cd C:\src\autoXAK\mobile
dir                          # Should list pubspec.yaml, lib/, test/, etc.
```

This avoids Gradle path encoding errors and ensures `flutter build apk` succeeds on Windows.

---

## API Contracts

### Authentication (`/api/v1/auth/*`)

- **POST /guest** — Anonymous onboarding (no credentials)
- **POST /login** — Email + password (5–15 alphanumeric, 8–15 char password)
- **POST /register** — New account (same constraints)
- **GET /me** — Current session (Bearer token required)
- **Error Responses:** 401 (invalid credentials), 403 (guest proof mismatch), 409 (login exists), 429 (rate limit → Retry-After header)

### Recordings v2 (`/api/v2/trips*`)

- **PUT /vehicle** — Vehicle profile (fuel type, mass, displacement)
- **POST /trips** — Create trip session (trip_id UUID, started_at_ms epoch)
- **PUT /trips/{trip_id}/chunks/{sequence}** — Upload GPS + motion chunk (1–1000 points)
- **POST /trips/{trip_id}/complete** — End trip (end_reason enum: `completed`, `crash_detected`, `manual_stop`)

### Analytics v1 (`/api/v1/users/*`)

- **GET /me** — Current user snapshot
- **GET /{user_id}/dashboard** — Pre-trip dashboard (savings, oil%, trip count, CPA offer)
- **GET /{user_id}/trips** — Trip history list (paginated, default 100)
- **GET /{user_id}/analytics/period** — Detailed analytics for date range (summary + trips array)

---

## Offline Sync & Crash Recovery

### Offline Flow

1. **Trip Start** — Write to SQLite `pending_trips` + start ForegroundService
2. **Recording** — **50 Hz motion + 1 Hz GPS** → TelemetryBuffer → immutable 500-point chunks
3. **Network Loss** — Queue persists in SQLite, notification stays visible
4. **Network Restore** → OfflineSyncEngine wakes, resumes chunk upload
5. **Trip Complete** — POST `/trips/{trip_id}/complete`, then sync all chunks before closing session

### Crash Recovery

- **Recoverable (< 12h old):** Reopen trip, resume chunk upload from last sequence
- **Stale (≥ 12h):** Finalize to `pending_trips` for manual retry
- **Duplicate Detection:** Trip hash (tripId + startedAtMs) prevents re-upload on 409 Conflict

---

## Privacy & Release Log Hygiene (152-ФЗ)

- **Policy link** — `PrivacyPolicyLink` (`lib/presentation/widgets/privacy_policy_link.dart`)
  opens **https://autoxak.ru/privacy** in the external browser. It is shown on the
  welcome screen, under the login/registration form and in the garage.
- **No PII in logs** — release builds never print coordinates, tokens or payloads.
  The few remaining diagnostics are gated behind `kDebugMode` + `debugPrint` and
  log only the error *type*. `avoid_print` is enabled in `analysis_options.yaml`,
  so a raw `print()` fails `flutter analyze --fatal-infos`.
- **Native logs** — Kotlin `Log.d/i/w/e` calls carry only lifecycle state
  ("Starting sensor collection", buffer sizes). Swift emits no `print`/`NSLog`.

---

## Field Test Protocol (Russian Road Test)

See [`FIELD_TEST_CHECKLIST.md`](./FIELD_TEST_CHECKLIST.md) for step-by-step instructions.

**TL;DR:** 15+ minute drive with locked screen, airplane mode, poor network → verify persistent notification, 50 Hz motion + 1 Hz GPS chunks, force-kill recovery, post-drive sync.

---

## Troubleshooting

| Issue | Cause | Fix |
|---|---|---|
| Gradle path error (non-ASCII) | Cyrillic user dir | `android.overridePathCheck=true` in gradle.properties |
| `flutter analyze` fails | Type inference / nullability | Run `flutter pub get` and retry; check Dart SDK version |
| Tests hang on sqflite | Multiple sqflite factories | Tests set mock factory once; restart test runner |
| APK build fails (SDK 36 vs 37) | compileSdk mismatch | Update `android/app/build.gradle`: `compileSdkVersion 37` |
| Prod APK connects to wrong endpoint | Env var not set | Verify `flutter build apk --dart-define=FLAVOR=prod` is used |
| iOS build fails (code signing) | Missing certificates | Use Codemagic or macOS GitHub Actions runner |

---

## Project Structure

```
mobile/
├── lib/
│   ├── env.dart                                 # Flavor config (dev/prod, API host)
│   ├── main.dart                                # App entry point, theming
│   ├── data/
│   │   ├── datasources/
│   │   │   ├── local/
│   │   │   │   ├── app_database.dart            # SQLite schema, migrations, queues
│   │   │   │   └── secure_storage.dart          # Keychain/Keystore token storage
│   │   │   └── remote/
│   │   │       ├── auth_api.dart                # Auth endpoints
│   │   │       ├── dio_client.dart              # HTTP client, Bearer + 401 interceptors
│   │   │       ├── profile_api.dart             # Profile, dashboard, history
│   │   │       └── recordings_api.dart          # v2 Recordings + v1 legacy API
│   │   ├── models/
│   │   │   ├── auth_dto.dart                    # ✓ Contract tests
│   │   │   ├── recording_dto.dart               # ✓ Contract tests
│   │   │   └── analytics_dto.dart               # ✓ Contract tests
│   │   ├── repositories_impl/
│   │   │   ├── auth_repository_impl.dart        # Login/register/guest merge logic
│   │   │   └── sensor_repository.dart           # GPS + motion sensor fusion
│   │   └── services/
│   │       ├── offline_sync_engine.dart         # Chunk upload orchestration
│   │       ├── crash_recovery_manager.dart      # Stale trip finalization
│   │       ├── telemetry_buffer.dart            # 50 Hz motion / 1 Hz GPS dual buffer
│   │       ├── chunk_builder.dart               # GPS + motion chunk assembly
│   │       └── chunk_stream_builder.dart        # Streamed chunking from SQLite
│   ├── domain/models/                           # Plain, codegen-free models
│   │   ├── auth_exception.dart
│   │   ├── auth_session.dart
│   │   ├── dashboard_snapshot.dart
│   │   ├── history_data.dart
│   │   ├── sensor_reading.dart                  # GPS point, motion point, chunk schema
│   │   ├── trip_result.dart
│   │   └── vehicle_catalog.dart
│   ├── infrastructure/native/
│   │   └── sensor_bridge.dart                   # Method/EventChannel bridge to native
│   ├── presentation/
│   │   ├── routes/app_router.dart               # go_router + auth route guard
│   │   ├── pages/
│   │   │   ├── auth_page.dart                   # Welcome + login/register/guest
│   │   │   ├── dashboard_page.dart              # Pre-trip savings, trip count
│   │   │   ├── active_trip_page.dart            # Real-time HUD + swipe-to-stop
│   │   │   ├── trip_summary_page.dart           # Post-trip results, sync status
│   │   │   ├── garage_page.dart                 # Vehicle catalog / manual profile
│   │   │   ├── history_page.dart                # Trip list, progress chart, retry/delete
│   │   │   └── permissions_page.dart            # Location + notification prompts
│   │   └── widgets/
│   │       ├── theme.dart                       # Design tokens shared with the web app
│   │       ├── privacy_policy_link.dart         # 152-ФЗ «Политика обработки ПДн»
│   │       ├── progress_chart_card.dart         # Savings / smoothness chart
│   │       └── swipe_to_stop_rail.dart          # Accessible swipe-to-stop control
│   └── providers/                               # Riverpod graph
│       ├── auth_provider.dart
│       ├── dashboard_provider.dart
│       ├── analytics_provider.dart
│       ├── database_provider.dart
│       ├── recording_provider.dart
│       ├── recovery_provider.dart
│       ├── sync_provider.dart
│       └── vehicle_provider.dart
├── test/
│   ├── contract/
│   │   ├── auth_contract_test.dart              # auth endpoints + error cases
│   │   ├── recordings_v2_contract_test.dart     # v2 trips, chunks, vehicle
│   │   ├── analytics_contract_test.dart         # dashboard, history, analytics
│   │   ├── dashboard_parsers_test.dart
│   │   └── history_parsers_test.dart
│   ├── presentation/
│   │   ├── pages/                               # auth, dashboard, garage, history, ...
│   │   └── swipe_to_stop_rail_test.dart
│   ├── auth_recording_lifecycle_test.dart
│   ├── auth_repository_test.dart
│   ├── auth_stage_c1_test.dart
│   ├── database_v2_test.dart
│   ├── offline_sync_test.dart
│   ├── recording_pipeline_test.dart
│   ├── sensor_bridge_test.dart
│   ├── sensor_models_test.dart
│   ├── vehicle_persistence_test.dart
│   └── widget_test.dart                         # Smoke test
├── android/
│   ├── app/src/main/
│   │   ├── AndroidManifest.xml                  # Permissions, ForegroundService config
│   │   ├── res/mipmap-*/                        # Brand launcher icon (legacy + adaptive)
│   │   └── kotlin/com/autoxak/mobile/
│   │       ├── MainActivity.kt                  # Channel registration
│   │       ├── sensors/SensorCollector.kt       # 50 Hz IMU + 1 Hz GPS
│   │       └── services/RecordingForegroundService.kt
│   └── gradle.properties                        # android.overridePathCheck=true
├── ios/
│   └── Runner/
│       ├── AppDelegate.swift
│       ├── SceneDelegate.swift
│       ├── SensorStreamManager.swift            # CoreMotion + CoreLocation
│       └── Assets.xcassets/AppIcon.appiconset/  # Brand app icon
├── pubspec.yaml                                 # Dependencies, build config
└── README.md                                    # This file
```

---

## Continuous Integration

### GitHub Actions (Optional)

```yaml
name: Flutter Test & Build
on: [push, pull_request]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/setup-python@v5
      - run: |
          curl -JL https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.24.0-stable.tar.xz | tar xJ
          export PATH="$PATH:$PWD/flutter/bin"
      - run: cd mobile && flutter pub get && flutter analyze --fatal-infos && flutter test
      - run: cd mobile && flutter build apk --debug --obfuscate
```

### Local Pre-commit Hook

Create `.git/hooks/pre-commit`:

```bash
#!/bin/bash
cd mobile
flutter analyze --fatal-infos || exit 1
flutter test --no-pub || exit 1
```

---

## Support & Links

- **Backend Repo:** `app/api/auth.py`, `app/schemas/recordings.py`, `app/main.py`
- **OpenAPI Schema:** Auto-generated at `/api/openapi.json` on running backend
- **Field Test:** [`FIELD_TEST_CHECKLIST.md`](./FIELD_TEST_CHECKLIST.md)
- **Status:** Stage D complete — ready for field testing on real devices
