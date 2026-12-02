# AutoXAK Mobile — Cockpit Telemetry & Safety Analysis

**Status:** Milestone 5 — M4 cleanup, production build check, end-to-end verification, field-test protocol ready.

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
- **Offline Sync** — SQLite 50Hz/1Hz dual-buffer, immutable chunks, server idempotence (trip_id hash)
- **Recordings** — v2 Chunked API (`/api/v2/trips/*`), vehicle profile, GPS + motion fusion
- **Analytics** — v1 Dashboard + history (`/api/v1/users/*`), period summaries, trip snapshots
- **Crash Recovery** — 12h stale-trip finalization, duplicate detection via chunk hash
- **Persistent Notification** — Always-on HUD, offline queue badge, real-time sensor telemetry
- **Contract Testing** — 52 DTO roundtrip + schema validation tests vs OpenAPI schema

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
- API endpoint: `https://localhost:8000` (or `http://192.168.1.X:8000` over LAN)
- Simulator detection: **enabled** (SensorRecording uses mocked data)
- Logging: **verbose** (all API requests, sync transitions, crash recovery)

### 2. Run Full Test Suite

```bash
flutter test                          # 102 tests: 52 contract + 50 widget/unit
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
- Check permissions in `AndroidManifest.xml` (Location, BODY_SENSORS, Calendar)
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
| `API_HOST`     | `https://localhost:8000`   | `https://autoxak.ru` | Backend API base URL   |
| `DEVICE_ID`    | Generated on first run     | Persisted in keychain | Device fingerprint for idempotence |

### Android Native Config

- **compileSdk / targetSdk:** 37 (API level 37, Android 13+)
- **minSdk:** 24 (Android 7.0, 2016+)
- **ForegroundService:** Kotlin, runs always during trip recording
- **Permissions:**
  - `ACCESS_FINE_LOCATION` (GPS)
  - `ACCESS_COARSE_LOCATION` (network-based fallback)
  - `BODY_SENSORS` (accelerometer, gyroscope)
  - `FOREGROUND_SERVICE` (persistent notification)
  - `READ_CALENDAR` / `WRITE_CALENDAR` (optional for trip metadata)
  - `SCHEDULE_EXACT_ALARM` (future: trip reminders)

### iOS Native Config

- **Deployment Target:** iOS 12.0+
- **Swift & Objective-C interop:** Enabled (bridging headers in `ios/Runner`)
- **Background Modes:**
  - `location` — continuous GPS updates
  - `motion` — MotionActivity always-on
- **Permissions (Info.plist):**
  - `NSLocationWhenInUseUsageDescription` — in-trip permission prompt
  - `NSLocationAlwaysAndWhenInUseUsageDescription` — persistent location
  - `NSMotionUsageDescription` — accelerometer access
  - `NSCalendarsUsageDescription` — trip metadata (optional)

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
2. **Recording** — 50Hz GPS + 1Hz motion → TelemetryBuffer → immutable 500-point chunks
3. **Network Loss** — Queue persists in SQLite, notification stays visible
4. **Network Restore** → OfflineSyncEngine wakes, resumes chunk upload
5. **Trip Complete** — POST `/trips/{trip_id}/complete`, then sync all chunks before closing session

### Crash Recovery

- **Recoverable (< 12h old):** Reopen trip, resume chunk upload from last sequence
- **Stale (≥ 12h):** Finalize to `pending_trips` for manual retry
- **Duplicate Detection:** Trip hash (tripId + startedAtMs) prevents re-upload on 409 Conflict

---

## Field Test Protocol (Russian Road Test)

See [`FIELD_TEST_CHECKLIST.md`](./FIELD_TEST_CHECKLIST.md) for step-by-step instructions.

**TL;DR:** 15+ minute drive with locked screen, airplane mode, poor network → verify persistent notification, 50Hz/1Hz chunks, force-kill recovery, post-drive sync.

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
│   ├── env.dart                                 # Flavor config (dev/prod)
│   ├── main.dart                                # App entry point, theming
│   ├── data/
│   │   ├── datasources/
│   │   │   ├── local/
│   │   │   │   ├── app_database.dart            # SQLite migrations, schema
│   │   │   │   └── secure_storage.dart          # Keychain/Keystore token storage
│   │   │   └── remote/
│   │   │       ├── auth_api.dart                # Auth endpoints
│   │   │       ├── dio_client.dart              # HTTP client, interceptors
│   │   │       ├── profile_api.dart             # User profile, dashboard
│   │   │       └── recordings_api.dart          # v2 Recordings + v1 legacy API
│   │   ├── models/
│   │   │   ├── auth_dto.dart                    # ✓ Contract tests (not wired to live APIs)
│   │   │   ├── recording_dto.dart               # ✓ Contract tests
│   │   │   └── analytics_dto.dart               # ✓ Contract tests
│   │   ├── repositories_impl/
│   │   │   ├── auth_repository_impl.dart        # Login/register/guest merge logic
│   │   │   └── sensor_repository.dart           # GPS + motion sensor fusion
│   │   └── services/
│   │       ├── offline_sync_engine.dart         # Chunk upload orchestration
│   │       ├── crash_recovery_manager.dart      # Stale trip finalization
│   │       ├── telemetry_buffer.dart            # 50Hz/1Hz dual buffer
│   │       └── chunk_builder.dart               # GPS + motion chunk assembly
│   ├── domain/
│   │   ├── models/
│   │   │   ├── auth_session.dart
│   │   │   ├── sensor_reading.dart              # GPS point, motion point, chunk schema
│   │   │   └── trip.dart
│   │   └── repositories/
│   │       └── auth_repository.dart             # Abstract contract
│   ├── presentation/
│   │   ├── pages/
│   │   │   ├── auth_page.dart                   # Welcome + login/register/guest
│   │   │   ├── dashboard_page.dart              # Pre-trip savings, trip count
│   │   │   ├── active_trip_hud_page.dart        # Real-time HUD + recording indicator
│   │   │   ├── trip_summary_page.dart           # Post-trip results, sync status
│   │   │   └── history_page.dart                # Trip list, detail modal, retry/delete
│   │   ├── providers/
│   │   │   ├── auth_provider.dart               # Auth state (Riverpod)
│   │   │   ├── dashboard_provider.dart          # Dashboard data + cache
│   │   │   ├── analytics_provider.dart          # History + detail fetch
│   │   │   └── trip_detail_provider.dart        # Single trip state
│   │   └── widgets/
│   │       ├── theme.dart                       # Theming (SF Pro Display, colors)
│   │       ├── persistent_notification.dart     # Android/iOS notification UI
│   │       ├── offline_queue_badge.dart         # Pending trip count badge
│   │       └── safety_hud_widgets.dart          # Cockpit HUD components
│   └── constants/
│       └── app_constants.dart                   # API endpoints, timeouts, thresholds
├── test/
│   ├── contract/
│   │   ├── auth_contract_test.dart              # 20 tests: auth endpoints + error cases
│   │   ├── recordings_v2_contract_test.dart     # 20 tests: v2 trips, chunks, vehicle
│   │   └── analytics_contract_test.dart         # 12 tests: dashboard, history, analytics
│   ├── auth_repository_test.dart                # 5 tests: guest/login/register flow
│   ├── offline_sync_test.dart                   # 11 tests: sync engine, crash recovery
│   ├── presentation/pages/
│   │   ├── auth_page_test.dart
│   │   ├── dashboard_page_test.dart
│   │   ├── history_page_test.dart
│   │   ├── trip_summary_page_test.dart
│   │   └── active_trip_hud_test.dart
│   └── widget_test.dart                         # Smoke test
├── android/
│   ├── app/src/main/
│   │   ├── AndroidManifest.xml                  # Permissions, ForegroundService config
│   │   └── kotlin/com/autoxak/mobile/
│   │       └── ForegroundServiceBridge.kt       # Native service lifecycle
│   └── gradle.properties                        # android.overridePathCheck=true
├── ios/
│   ├── Runner/
│   │   ├── GeneratedPluginRegistrant.swift      # Plugin registration
│   │   └── Runner-Bridging-Header.h             # Swift/Objc interop
│   └── Runner.xcodeproj/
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
- **Status:** M5 (ready for production release after field test + minor hardening)

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
