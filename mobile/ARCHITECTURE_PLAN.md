# autoXAK Mobile App Architecture Plan
## Phase 0: Codebase Audit & Architecture Specification

**Status:** Complete Audit (PWA, API, Backend Analysis)  
**Target:** Cross-platform iOS + Android native background telemetry pipeline with complete feature parity to PWA  
**Approval Gate:** This document requires explicit "Approved, proceed to Milestone 1" before implementation begins.

---

## 1. API Contract Matrix

### Authentication (Yandex ID OAuth 2.0 + Guest Mode + Credentials)

| Endpoint | Method | Auth | Request | Response | Mobile Use |
|---|---|---|---|---|---|
| `/api/v1/auth/guest` | POST | None | `{}` | `{token, user_id, car_id, is_guest, name}` | Guest session creation |
| `/api/v1/auth/register` | POST | Optional Bearer (guest merge) | `{login, password, guest_id?}` | `{token, user_id, name, is_guest}` | Register new user (login/password) |
| `/api/v1/auth/login` | POST | Optional Bearer (guest merge) | `{login, password, guest_id?}` | `{token, user_id, name, is_guest}` | Login existing user (login/password) |
| `/api/v1/auth/yandex/login` | GET/POST | Optional Bearer (guest merge) | — | `{url: "https://oauth.yandex.ru/authorize?..."}` | Initiate Yandex OAuth flow |
| `/api/v1/auth/yandex/callback` | GET | None | `code`, `state` (Yandex) | HTML bridge (web) or JSON (mobile, see Section 6) | OAuth redirect destination |
| `/api/v1/auth/me` | GET | Bearer JWT | — | `{token, user_id, name, car_id, is_guest}` | Verify active session / refresh token |
| `/api/v1/auth/handshake` | POST | None | `{device_id, preferred_car_id?}` | `{token, user_id, car_id, is_new_user, is_guest}` | Mobile device fingerprint → guest token (alternative to `/guest`) |

**Key Auth Facts:**
- Tokens are JWT-based (`Bearer <token>` in `Authorization: Bearer` header)
- Guest mode is fully supported: auto-create guest on first launch via `/api/v1/auth/guest`
- **Credentials auth** (`/register` + `/login`): Login is 5–15 ASCII letters only; password is 8–15 characters; 4 failures within 5 min → 300s lockout (429 with Retry-After header)
- **Yandex OAuth:** On mobile, use system WebAuthenticationSession (iOS `ASWebAuthenticationSession`, Android Chrome Custom Tabs via `flutter_web_auth_2`). See Section 6 for exact flow.
- **Guest merge:** Pass existing guest Bearer token to `/api/v1/auth/register`, `/api/v1/auth/login`, or `/api/v1/auth/yandex/login`; server transfers all trips and balances atomically, marks guest `merged_into` = target ID
- Tokens persist in OS secure storage (Keychain on iOS, Encrypted SharedPreferences on Android)
- `/api/v1/auth/me` also refreshes the token (returns a fresh JWT)

---

### Trip Recording API v2 (Primary Mobile Endpoint)

| Endpoint | Method | Auth | Request | Response | Mobile Pattern |
|---|---|---|---|---|---|
| `/api/v2/vehicle` | GET | Bearer JWT | — | `{vehicle: {...} \| null}` | Load vehicle profile |
| `/api/v2/vehicle` | PUT | Bearer JWT | `{vehicle_id, make?, model?, fuel_type, mass_kg?, displacement_l?, ...}` | `{vehicle: {...}}` | Save vehicle profile before trip start |
| `/api/v2/trips` | POST | Bearer JWT | `{trip_id, started_at_ms, vehicle, device}` | `{trip_id, schema_version, started_at_ms, status}` | Create trip session (idempotent) |
| `/api/v2/trips/{trip_id}/chunks/{sequence}` | PUT | Bearer JWT | `{gps: [...], motion: [...]}` | `{trip_id, sequence, status, duplicate}` | Upload 1–1000 points per chunk (max 1000 total points per chunk) |
| `/api/v2/trips/{trip_id}/complete` | POST | Bearer JWT | `{ended_at_ms, chunk_count, end_reason, control?}` | `{trip_id, status, fuel_estimate, ...}` | Finalize trip after all chunks uploaded |
| `/api/v2/trips` | GET | Bearer JWT | `limit=50, offset=0` | `{trips: [...], total, limit, offset}` | List user's completed trips |
| `/api/v2/trips/{trip_id}` | GET | Bearer JWT | — | `{trip_id, status, started_at_ms, fuel_estimate, ...}` | Get trip details & fuel estimate |
| `/api/v2/trips/{trip_id}/export` | GET | Bearer JWT | — | Streaming JSON blob | Full raw GPS + motion export |

**Key Recording Facts:**
- **Chunk idempotency:** Each chunk has a deterministic SHA-256 hash of JSON-serialized `{gps: [...], motion: [...]}`; retries with identical content return `duplicate: true`
- **Sequence:** 0–119999 (enough for one chunk per second over 24 hours)
- **Points per chunk:** 1–1000 total (mixed GPS + motion)
- **Trip completion:** Requires all chunks from 0 through `chunk_count - 1` to exist; server validates continuity
- **GPS points schema:**
  ```
  {
    timestamp_ms: 1700000000000,  // epoch ms (required)
    latitude: 55.7558,              // degrees (required)
    longitude: 37.6173,             // degrees (required)
    speed_mps: 12.5,                // nullable, m/s, 0–150
    accuracy_m: 10.0,               // nullable, m (required for usable model interval)
    speed_source: "gps" | "derived" | "missing",  // required
    altitude_m: 150.0,              // nullable, m
    altitude_accuracy_m: 5.0,       // nullable, m
    heading_deg: 45.0,              // nullable, degrees 0–360
    speed_accuracy_mps: 1.0         // nullable, m/s
  }
  ```
- **Motion points schema:**
  ```
  {
    timestamp_ms: 1700000000000,    // epoch ms (required)
    event_timestamp_ms: 123.45,     // nullable, browser-relative ms
    ax: 0.5,                        // nullable, m/s² (includes gravity per flag)
    ay: -0.2,                       // nullable, m/s²
    az: 9.81,                       // nullable, m/s² (includes gravity per flag)
    gx: 5.0,                        // nullable, **degrees/s** (beta, angular velocity about device x-axis)
    gy: -2.0,                       // nullable, **degrees/s** (gamma, angular velocity about device y-axis)
    gz: 1.0,                        // nullable, **degrees/s** (alpha, angular velocity about device z-axis)
    acceleration_includes_gravity: true,  // required boolean (true = raw acceleration includes 9.81 offset)
    interval_ms: 20.0               // nullable, ms (device-reported event interval)
  }
  ```
- **Fuel estimate:** Returned on completion; status can be `model_unavailable`, `quality_flags` list may include `prediction_failed`, `gps_sample_limit_exceeded`
- **⚠️ CRITICAL: v2 endpoints DO NOT credit user balance.** They only store raw telemetry and return fuel estimates for reference.
  - v2 trips appear in `/api/v2/trips` list but **user's `total_savings_rub`, `total_fuel_saved_liters`, `range_bank_km`, `total_distance_km`, `total_trips` are NOT incremented by v2 completion**
  - Fuel estimate is calculated but **savings are explicitly `"unavailable"` per RECORDING_API.md** (line 87: "savings_status is always unavailable until a separately validated virtual driving scenario exists")
  - **Mobile must use `/api/v1/telemetry/session` to credit user balance** (see Legacy v1 API section below)

---

### Legacy v1 Telemetry Session API (PWA Compatible)

| Endpoint | Method | Auth | Request | Response | Mobile Use |
|---|---|---|---|---|---|
| `/api/v1/telemetry/session` | POST | Bearer JWT | `{session_id, user_id, car_id, telemetry_stream, raw_recording?}` | `{session_id, status, cost_savings_rub, smooth_score, ...}` | Fallback for complete session in one POST (PWA compat) |
| `/api/v1/telemetry/preview` | POST | Bearer JWT | `{session_id, user_id, car_id, telemetry_stream, sampling_stride}` | `{cost_savings_rub, smooth_score, math_status}` | Live estimate (in-trip feedback) |

**Key Facts:**
- **v1 `telemetry_stream` (legacy):** Array of `{t, ax, ay, az, gx, gy, gz, speed, lat, lon}`
  - `t`: seconds (float, monotonic, relative to trip start)
  - `ax, ay, az`: m/s² (device-aligned linear acceleration without gravity per PWA's DeviceMotionEvent logic)
  - `gx, gy, gz`: degrees/s (angular velocity)
  - `speed`: m/s (from GPS)
  - `lat, lon`: degrees (nullable)
- **`raw_recording` (new):** Optional structured GPS + motion streams
- **`sampling_stride`:** Integer for preview decimation (e.g., stride=10 means send every 10th point)
- **Post-trip results credit instantly** (atomic transaction) if online; balance updates immediately in returned `ExtendedTripCalculationResult`

---

### Profile & Dashboard APIs

| Endpoint | Method | Auth | Request | Response | Mobile Use |
|---|---|---|---|---|---|
| `/api/v1/users/me` | GET | Bearer JWT | — | `{user_id, car_id, fuel_price_rub, total_savings_rub, total_trips, total_distance_km}` | Get current session user info |
| `/api/v1/users/{user_id}/profile` | GET | Bearer (owner) | — | `{user_id, car_id, fuel_price_rub, service_cost_rub, current_oil_wear_percent}` | Load user profile |
| `/api/v1/users/{user_id}/profile` | POST | Bearer (owner) | `{car_id?, fuel_price_rub?, service_cost_rub?, current_oil_wear_percent?, fuel_consumption?}` | `{status, user_id, car_id}` | Update profile |
| `/api/v1/users/{user_id}/dashboard` | GET | Bearer (owner) | — | `{user_id, car_id, fuel_price_rub, total_savings_rub, month_savings_rub, total_trips, total_distance_km, cpa_recommended}` | Pre-Trip Dashboard data |
| `/api/v1/users/{user_id}/trips` | GET | Bearer (owner) | `limit=100` | `{total_trips, trips: [{session_id, created_at, duration_seconds, distance_km, total_savings_rub}]}` | Trip list (history) |
| `/api/v1/users/{user_id}/analytics/period` | GET | Bearer (owner) | `start_date?, end_date?, all_time?, limit=200, offset=0` | `{start_date, end_date, summary: {...}, trips: [...]}` | Period analytics (7/30 day summary) |
| `/api/v1/vehicles/catalog` | GET | None | — | `{catalog: [{id, make, model, trim, full_name, base_city_fuel_rate_l100km, ...}]}` | Vehicle catalog lookup |
| `/api/v1/vehicles/synthesize` | POST | Bearer | `{make?, model?, year?, transmission?, mass_kg?, displacement_l?, turbo?, fuel_type?}` | `{car_id, mass_kg, displacement_l, ...}` | Synthesize custom vehicle profile |

---

### Progress & Metrics APIs

| Endpoint | Method | Auth | Request | Response | Mobile Use |
|---|---|---|---|---|---|
| `/api/v1/users/{user_id}/progress` | GET | Bearer (owner) | `days=7, utc_offset_minutes=0` | `{period_start, period_end, progress_pct, metric_history}` | Weekly/monthly smoothness progress |
| `/api/v1/trips/{session_id}/board-computer` | POST | Bearer (owner) | `{board_computer_consumption_l100km}` | `{status, board_computer_consumption_l100km}` | Attach real fuel consumption measurement |

---

## 2. Sensor Specifications & Background Execution

### IMU (Accelerometer + Gyroscope)

**Requirements:**
- **Sampling rate:** 50 Hz nominal (±10%)
- **Axes (Device frame):**
  - `ax`: device x-axis acceleration (m/s², typically lateral when mounted in car)
  - `ay`: device y-axis acceleration (m/s², typically forward/backward)
  - `az`: device z-axis acceleration (m/s², typically vertical)
- **Gravity handling:** 
  - **Input expectation:** Raw acceleration **including gravity** in all three axes (m/s²)
  - Set `acceleration_includes_gravity: true` in every motion point
  - **Backend does the work:** `IMUAlignmentService` (app/core/dsp/alignment.py) estimates gravity vector from stationary periods, then subtracts it to extract true dynamic acceleration for maneuver detection and smoothness scoring
  - **Why this design:** Different platforms report acceleration differently; unified backend extraction ensures consistency
- **Gyroscope:** Angular velocity derivatives (degrees/s):
  - **Platform native (native code emits):**
    - **Android:** `SensorManager.TYPE_GYROSCOPE` → rad/s, **must convert to degrees/s before sending to Dart** (multiply by 180/π ≈ 57.2958)
    - **iOS:** `CMMotionManager.gyroData` → rad/s, **must convert to degrees/s before sending to Dart**
  - **Mapping to v2 API fields (after conversion to degrees/s):**
    - `gx = rotationRate.x * 57.2958` (rotation around device x-axis)
    - `gy = rotationRate.y * 57.2958` (rotation around device y-axis)
    - `gz = rotationRate.z * 57.2958` (rotation around device z-axis)
  - **Why degrees/s:** Browser `DeviceMotionEvent.rotationRate` returns degrees/s (index.html line 1557–1559 confirms this)
- **Sign convention:** Match native platform conventions; backend ISO 8855 alignment handles coordinate frame transformation
- **Missing values:** Store as `null`, **never** replace with zero or repeat last value
- **Interval:** Capture device-reported event interval if available; backend tolerates ±10% jitter

**Android Native (Kotlin):**
```kotlin
// SensorManager.TYPE_ACCELEROMETER (0x01) → m/s² (includes gravity)
// SensorManager.TYPE_GYROSCOPE (0x04) → rad/s, **convert to deg/s**
// AndroidX: Use SensorManager + SensorEventListener with HIGH_SAMPLING_RATE permission (API 31+)
// Sampling period: (1.0 / 50.0) * 1_000_000 µs = 20,000 µs

val accelerometerX_mps2 = event.values[0]  // No conversion needed
val gyroX_degs = event.values[0] * 57.2958  // Convert rad/s → deg/s
```

**iOS Native (Swift):**
```swift
// CMMotionManager emits acceleration in g-units (NOT m/s²)
// motion.userAcceleration EXCLUDES gravity (not included)
// motion.gravity IS gravity (can be used to compute total acceleration)
// iOS sign convention is inverted relative to Android: face-up flat = {0, 0, -1.0 g}

// To match backend expectation (raw m/s² including gravity):
let totalGx = -(motion.gravity.x + motion.userAcceleration.x) * 9.80665  // m/s² including gravity, negated to match Android convention
let totalGy = -(motion.gravity.y + motion.userAcceleration.y) * 9.80665  // m/s² including gravity, negated
let totalGz = -(motion.gravity.z + motion.userAcceleration.z) * 9.80665  // m/s² including gravity, negated

// Gyroscope: rad/s → degrees/s
let gx = motion.rotationRate.x * (180.0 / .pi)
let gy = motion.rotationRate.y * (180.0 / .pi)
let gz = motion.rotationRate.z * (180.0 / .pi)

// Set deviceMotionUpdateInterval = 0.02 (1/50 Hz)
// Operation queue: dedicated background OperationQueue with qos: .background
```

**Key fact:** iOS and Android acceleration signs differ due to device orientation convention:
- Android `TYPE_ACCELEROMETER`: +9.80665 m/s² when flat face-up (Z points upward)
- iOS `CMMotionManager`: -9.80665 m/s² when flat face-up (Z points downward)
- Mobile app must negate iOS values to align with Android convention before sending to backend
- Backend's `IMUAlignmentService` then normalizes via gravity extraction (stationary-period mean/median), so as long as gravity is included and consistent in sign, alignment succeeds

---

### GNSS (GPS)

**Requirements:**
- **Sampling rate:** 1 Hz nominal (±20%)
- **Coordinates:** WGS84 latitude/longitude (degrees), ±90 / ±180 valid range
- **Speed:** From GPS receiver (m/s), 0–150 m/s, nullable if unavailable
- **Accuracy:** Horizontal dilution of position (meters), ≥ 0, nullable
  - Backend requires accuracy ≤ 50 m for "usable" interval
- **Altitude:** Optional (meters), nullable
- **Timestamps:** Unix epoch milliseconds (must increase monotonically, no duplicates)
- **Speed source:** Enum: `gps` (measured), `derived` (calculated from lat/lon delta), `missing` (unavailable)
  - **Backend rule:** If `speed_mps` is null, `speed_source` must be `missing`
- **Dropout handling:** Gracefully handle tunnels/garages; store only valid callbacks

**Android Native (Kotlin):**
```kotlin
// LocationManager + requestLocationUpdates()
// or FusedLocationProviderClient (Google Play Services)
// Permissions: ACCESS_FINE_LOCATION + ACCESS_BACKGROUND_LOCATION (API 29+)
// Set minimum update interval to ~1000 ms, minimum distance to 1 m
```

**iOS Native (Swift):**
```swift
// CLLocationManager.startUpdatingLocation()
// Set desiredAccuracy = kCLLocationAccuracyBestForNavigation
// allowsBackgroundLocationUpdates = true
// pausesLocationUpdatesAutomatically = false
// activityType = .automotiveNavigation
// Permission: NSLocationAlwaysAndWhenInUseUsageDescription in Info.plist
```

---

### Background Execution & Screen Lock Guarantee

**iOS:**
- **UIBackgroundModes** (Info.plist): Add `location`
- **CLLocationManager:** `allowsBackgroundLocationUpdates = true`, `pausesLocationUpdatesAutomatically = false`
- **CMMotionManager:** Runs on dedicated background `OperationQueue`, unaffected by screen lock
- **Behavior:** Location and motion callbacks fire even with screen locked, as long as app remains not terminated
- **WakeLock:** Use `UIApplication.shared.isIdleTimerDisabled = true` to prevent screen auto-lock *during active recording* (optional for UX)

**Android:**
- **ForegroundService** (`android:foregroundServiceType="location"`):
  - Persistent notification with recording status (required by Android 8.0+)
  - Prevents system from killing process
- **WakeLock:** `Partial` wake lock (CPU on, screen may be off) via `PowerManager`
- **Permissions:** `ACCESS_FINE_LOCATION`, `ACCESS_BACKGROUND_LOCATION` (API 29+), `POST_NOTIFICATIONS` (API 33+/Android 13+), `HIGH_SAMPLING_RATE_SENSORS` (API 31+)
  - **Note:** `POST_NOTIFICATIONS` required for foreground service notification display on API 33+
- **Battery optimization guidance:** Detect Doze mode via `BatteryManager`, link to system settings for OEM-specific battery optimization allowlisting (Xiaomi, Samsung, Huawei)
- **Behavior:** Sensors and location continue in background as long as ForegroundService is active

**Shared (Both Platforms):**
- Buffered data persists to SQLite even if app is killed during recording
- No synthetic data fabrication on resume; only logged/buffered points are sent
- Max 24-hour recording limit (enforced client-side, server-side validation on completion)

---

## 3. Offline SQLite Schema & Sync State Machine

### SQLite Schema (Drift or sqflite)

```sql
-- Active recording session (at most one per user at a time)
CREATE TABLE active_trip (
  session_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  car_id TEXT NOT NULL,
  started_at_ms INTEGER NOT NULL,
  started_at_wall_ms INTEGER NOT NULL,  -- wall clock for pause detection
  
  -- Accumulation fields
  accumulated_active_ms INTEGER NOT NULL DEFAULT 0,
  last_checkpoint_ms INTEGER NOT NULL,
  
  -- Live counters (updated from in-memory buffer every 10–15 sec flush)
  live_distance_km REAL NOT NULL DEFAULT 0.0,
  live_harsh_starts INTEGER NOT NULL DEFAULT 0,
  live_harsh_brakes INTEGER NOT NULL DEFAULT 0,
  live_bumps_count INTEGER NOT NULL DEFAULT 0,
  
  -- Flushed telemetry chunks (immutable, appended-only)
  -- These are JSON arrays of 50–1000 points each, stored as immutable chunks
  -- NOT continuously rewritten; only new chunks appended
  
  created_at INTEGER NOT NULL
);

-- Immutable telemetry chunk (chunk 0, 1, 2, ... for active_trip)
-- Flushed every 10–15 seconds or when buffer reaches 500 points
CREATE TABLE active_trip_chunks (
  session_id TEXT NOT NULL,
  sequence INTEGER NOT NULL,
  
  -- Telemetry data (immutable after flush)
  telemetry_stream TEXT NOT NULL,  -- JSON array of TelemetryPoint
  gps_samples TEXT NOT NULL,       -- JSON array of GPSPoint
  motion_samples TEXT NOT NULL,    -- JSON array of MotionPoint
  
  -- Metadata
  min_timestamp_ms INTEGER NOT NULL,
  max_timestamp_ms INTEGER NOT NULL,
  point_count INTEGER NOT NULL,
  
  created_at INTEGER NOT NULL,
  
  PRIMARY KEY (session_id, sequence),
  FOREIGN KEY (session_id) REFERENCES active_trip(session_id)
);

-- Completed/pending trips awaiting upload
CREATE TABLE pending_trips (
  session_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  car_id TEXT NOT NULL,
  
  -- Timestamps
  started_at_ms INTEGER NOT NULL,
  ended_at_ms INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  
  -- Serialized payload (single POST request to v1 API, or collection of chunks for v2)
  telemetry_stream TEXT,  -- JSON for v1 endpoint (legacy)
  gps_samples TEXT,       -- JSON for v2 raw_recording.gps
  motion_samples TEXT,    -- JSON for v2 raw_recording.motion
  end_reason TEXT NOT NULL,  -- "user", "interrupted", "duration_limit"
  
  -- Sync state
  status TEXT NOT NULL,   -- "PENDING", "UPLOADING", "SYNCED", "FAILED_PERMANENT"
  upload_attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  last_attempt_at INTEGER,
  
  -- Result (cached after successful POST)
  server_result TEXT      -- JSON of ExtendedTripCalculationResult
);

-- Chunked recording for v2 API (optional optimization)
CREATE TABLE pending_chunks (
  session_id TEXT NOT NULL,
  sequence INTEGER NOT NULL,
  
  -- Idempotency
  payload_hash TEXT NOT NULL,  -- SHA-256 of JSON-serialized {gps, motion}
  
  -- Serialized data (immutable after first save)
  gps_samples TEXT,            -- JSON array
  motion_samples TEXT,         -- JSON array
  
  -- Timestamps (for validation)
  min_timestamp_ms INTEGER,
  max_timestamp_ms INTEGER,
  
  created_at INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT "PENDING",  -- "PENDING", "UPLOADED", "ACKNOWLEDGED"
  
  PRIMARY KEY (session_id, sequence)
);

-- User profile snapshot for recording context
CREATE TABLE recording_vehicle (
  user_id TEXT PRIMARY KEY,
  vehicle_id TEXT NOT NULL,
  make TEXT,
  model TEXT,
  year INTEGER,
  transmission TEXT,
  fuel_type TEXT,  -- "gasoline", "diesel", "unknown"
  mass_kg REAL,
  displacement_l REAL,
  turbo INTEGER,  -- 0 = false, 1 = true, NULL = unknown
  
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
```

### In-Memory Buffering Strategy (Critical for Performance)

**Problem (Before):** Every 20 ms, append to `active_trip.motion_samples` TEXT column rewriting a multi-megabyte JSON string → 50 writes/sec × SQLite overhead = **catastrophic write amplification**.

**Solution (After):** Bounded in-memory ring buffer + periodic flush to immutable chunks.

```dart
class TelemetryBuffer {
  static const MAX_POINTS_PER_CHUNK = 500;  // Up to 500 points per chunk
  static const FLUSH_INTERVAL_MS = 10000;   // Flush every 10 seconds OR
  static const FLUSH_ON_POINT_COUNT = 500;  // when buffer reaches 500 points
  
  final List<TelemetryPoint> telemetryBuffer = [];
  final List<GPSPoint> gpsBuffer = [];
  final List<MotionPoint> motionBuffer = [];
  
  Timer? flushTimer;
  
  Future<void> addMotionPoint(MotionPoint point) async {
    motionBuffer.add(point);
    
    // Check if buffer should flush
    if (gpsBuffer.length + motionBuffer.length >= FLUSH_ON_POINT_COUNT) {
      await flush();
    }
  }
  
  Future<void> addGPSPoint(GPSPoint point) async {
    gpsBuffer.add(point);
    
    if (gpsBuffer.length + motionBuffer.length >= FLUSH_ON_POINT_COUNT) {
      await flush();
    }
  }
  
  Future<void> flush() async {
    if (gpsBuffer.isEmpty && motionBuffer.isEmpty) return;
    
    // Create immutable chunk in SQLite (single INSERT, not rewrite)
    final chunk = {
      'session_id': activeSessionId,
      'sequence': nextSequence++,
      'telemetry_stream': jsonEncode(telemetryBuffer),
      'gps_samples': jsonEncode(gpsBuffer),
      'motion_samples': jsonEncode(motionBuffer),
      'min_timestamp_ms': [...gpsBuffer, ...motionBuffer].map((p) => p.timestamp_ms).reduce(min),
      'max_timestamp_ms': [...gpsBuffer, ...motionBuffer].map((p) => p.timestamp_ms).reduce(max),
      'point_count': gpsBuffer.length + motionBuffer.length,
    };
    
    // Insert into active_trip_chunks (immutable, append-only)
    await db.insert('active_trip_chunks', chunk);
    
    // **CRITICAL:** Clear all three buffers to keep RAM bounded
    telemetryBuffer.clear();
    gpsBuffer.clear();
    motionBuffer.clear();
    
    // Update live counters in active_trip (single UPDATE, not bulk)
    await db.update(
      'active_trip',
      {'last_checkpoint_ms': DateTime.now().millisecondsSinceEpoch},
      where: 'session_id = ?',
      whereArgs: [activeSessionId],
    );
  }
  
  void startFlushTimer() {
    flushTimer = Timer.periodic(
      Duration(milliseconds: FLUSH_INTERVAL_MS),
      (_) => flush(),
    );
  }
  
  void stopFlushTimer() {
    flushTimer?.cancel();
    flushTimer = null;
  }
}
```

**Benefits:**
- **No write amplification:** Each flush is ONE INSERT (immutable row), not rewriting a mega-JSON string
- **Bounded memory:** Max 500 points × ~100 bytes = ~50 KB in RAM at any time
- **Crash safety:** If app dies, only current in-memory buffer is lost (10–15 sec of data); previous chunks already persisted
- **Easy chunking:** Chunks naturally align with v2 API (1–1000 points per chunk)

### Chunk Upload State Machine

```
START (Pre-Trip)
  ↓
  User opens app → Load active_trip (if exists and < 12h old, resume)
  ↓
  User taps "Start Trip"
    ├─ Save trip metadata to active_trip (session_id, started_at_ms)
    └─ Begin streaming IMU + GPS callbacks
  ↓
RECORDING (Motor Running, Screen On/Off)
  ├─ Every 20 ms: IMU callback → append to in-memory motion buffer
  ├─ Every ~1000 ms: GPS callback → append to in-memory GPS buffer
  ├─ Every 10–15 sec OR buffer >= 500 points: Flush to SQLite active_trip_chunks (immutable INSERT)
  │  └─ Update active_trip.last_checkpoint_ms
  └─ If duration > 24h OR points exceed limit → auto-finalize
  ↓
END (User Swipes "Stop Trip" or Interruption)
  ├─ Capture ended_at_ms (absolute time)
  ├─ Stop IMU/GPS callbacks
  ├─ Flush remaining in-memory buffer to active_trip_chunks
  ├─ Move active_trip metadata → pending_trips (copy, rename)
  ├─ Clear active_trip and active_trip_chunks
  └─ Attempt POST to `/api/v1/telemetry/session` (monolithic) OR chunked v2 flow
  ↓
UPLOADING (If Online)
  ├─ POST pending_trips payload (or PUT chunks if v2)
  ├─ If 200 OK:
  │  ├─ Update pending_trips.server_result = response
  │  ├─ Update pending_trips.status = "SYNCED"
  │  └─ Show summary with result (savings, metrics, etc.)
  │
  ├─ If 401 Unauthorized:
  │  ├─ Update pending_trips.status = "PENDING" (DO NOT MARK SYNCED)
  │  ├─ Trigger re-authentication flow (show login modal)
  │  ├─ Save `last_error = "Session expired; re-authenticate"`
  │  └─ Pause queue until user completes auth, then retry
  │
  ├─ If 409 Conflict (chunk already exists with different data):
  │  ├─ Inspect server state (retry GET /api/v2/trips/{trip_id} to compare chunks)
  │  ├─ If server chunk is identical → continue to next chunk
  │  ├─ If server chunk differs → mark `status = "FAILED_PERMANENT"` with error details
  │  └─ Show error to user with option to discard or retry
  │
  ├─ If 400 Bad Request OR 422 Unprocessable Entity (validation error):
  │  ├─ Mark `status = "FAILED_PERMANENT"` (never retry)
  │  ├─ Save `last_error = response.detail` (e.g., "Invalid GPS accuracy")
  │  └─ Show permanent error to user; allow manual trip deletion or export for debugging
  │
  └─ If 5xx / network error:
      ├─ Increment upload_attempts
      ├─ Exponential backoff (wait 2^attempts seconds, capped at 10 min)
      ├─ Update pending_trips.status = "PENDING" (keep trying)
      └─ Retry on next network connectivity change or timer
  ↓
SYNCED (Server Owns Result)
  └─ Trip credited, balance updated, offline queue cleared

FAILED_PERMANENT (Unrecoverable Error)
  ├─ User cannot retry automatically
  ├─ Show error details with option to:
  │  ├─ Delete the failed trip from local queue
  │  └─ Export raw trip data to file (for debugging/support)
  └─ Manual intervention may be required (contact support)

RESUME ON CRASH (Phone killed mid-recording)
  ├─ On next app launch: Check active_trip
  ├─ If exists AND created_at < now - 12h:
  │  ├─ Discard (stale)
  │  └─ Clear active_trip + active_trip_chunks
  ├─ If exists AND age < 12h:
  │  ├─ Restore session_id, trip metadata, live counters
  │  ├─ Restore to in-trip HUD
  │  ├─ Resume IMU/GPS callbacks (optionally prompt user: "Resume?" vs "Discard?")
  │  └─ User may then swipe to finish or continue
  └─ Proceed to normal UPLOADING flow
```

---

### Idempotency & Deduplication

**Chunk Idempotency (v2 API):**
- Compute SHA-256 of `JSON.stringify({gps, motion}, ordered keys, no spaces)` for every chunk
- Server checks `payload_hash` for duplicate sequences:
  - Same hash → `duplicate: true`, no data mutation
  - Different hash → 409 Conflict (mobile must retry with original data or fail)
- Mobile stores each chunk locally before uploading; only delete locally on server 200 OK

**Session Idempotency (v1 API):**
- `session_id` must be a valid RFC4122 UUID (mobile generates via `uuid.v4()` or `Uuid().v4()` package, or deterministic UUID5 from trip fingerprint)
- Compute digest of complete payload (excluding `user_id` for multi-attempt recovery)
- Server checks `request_hash`; replay with identical data returns cached result
- Mobile stores digest locally to detect if re-submit should use same session_id or fail
- **Important:** When v2 chunks have already been uploaded for a trip, the v1 completion call should include only the essential `telemetry_stream` and `raw_recording` fields (or omit `raw_recording` entirely and rely on v2 chunks). Do not duplicate the full raw data: v2 is the durable store, v1 is for DSP + balance credit. For long trips, `telemetry_stream` may be large (100,000+ points); apply `sampling_stride` if needed for preview mode (see `/api/v1/telemetry/preview`).

**Upload Retry with Exponential Backoff:**
```
attempt 1: immediate
attempt 2: wait 2 sec
attempt 3: wait 4 sec
attempt 4: wait 8 sec
...
attempt N: wait min(2^(N-1), 600) sec = max 10 min
```

---

## 4. App Architecture

### Folder Structure

```
mobile/
├── ARCHITECTURE_PLAN.md                    # This file
├── CLAUDE.md                               # Architecture invariants for future sessions
├── FIELD_TEST_CHECKLIST.md                 # 15+ minute locked-screen real drive protocol
├── README.md                               # Setup, flavors, signing, release instructions
│
├── lib/
│   ├── main.dart                           # App entry, flavor selection
│   ├── env.dart                            # Compile-time const for dev/prod flavors
│   │
│   ├── presentation/                       # UI Layer
│   │   ├── pages/
│   │   │   ├── auth_page.dart              # Login / Guest mode / Yandex ID
│   │   │   ├── dashboard_page.dart         # Pre-trip dashboard
│   │   │   ├── active_trip_page.dart       # In-trip HUD
│   │   │   ├── summary_page.dart           # Post-trip results
│   │   │   ├── garage_page.dart            # Vehicle setup
│   │   │   ├── history_page.dart           # Trip list & history
│   │   │   └── analytics_page.dart         # 7/30-day stats
│   │   │
│   │   ├── widgets/
│   │   │   ├── theme.dart                  # Design tokens (colors, typography)
│   │   │   ├── safe_area_wrapper.dart      # Notch/home indicator handling
│   │   │   ├── hud_glance.dart             # Safety HUD status glyphs
│   │   │   └── [other shared widgets]
│   │   │
│   │   └── routes/
│   │       └── app_router.dart             # go_router config (deep link handlers)
│   │
│   ├── domain/                             # Business Logic Layer
│   │   ├── models/
│   │   │   ├── trip.dart                   # Trip session, telemetry point, raw recording
│   │   │   ├── vehicle.dart                # Vehicle profile
│   │   │   ├── user.dart                   # User session, auth state
│   │   │   └── [other models]
│   │   │
│   │   ├── repositories/
│   │   │   ├── auth_repository.dart        # OAuth, JWT, guest mode
│   │   │   ├── trip_repository.dart        # Recording, chunking, offline sync
│   │   │   ├── vehicle_repository.dart     # Catalog, profiles
│   │   │   └── analytics_repository.dart   # Dashboard, history, progress
│   │   │
│   │   ├── usecases/                       # Optional: Use case abstractions
│   │   │   ├── start_trip_usecase.dart
│   │   │   ├── finish_trip_usecase.dart
│   │   │   └── [others]
│   │   │
│   │   └── services/
│   │       ├── sensor_service.dart         # IMU/GPS aggregation contract
│   │       └── offline_sync_service.dart   # Queue drain, retry logic
│   │
│   ├── data/                               # Data Layer
│   │   ├── datasources/
│   │   │   ├── local/
│   │   │   │   ├── sqlite_db.dart          # Drift DB initialization
│   │   │   │   ├── secure_storage.dart     # JWT, session tokens (flutter_secure_storage)
│   │   │   │   └── [other local sources]
│   │   │   │
│   │   │   └── remote/
│   │   │       ├── dio_client.dart         # HTTP client setup (Dio + interceptors)
│   │   │       ├── auth_api.dart           # /api/v1/auth/* endpoints
│   │   │       ├── recordings_api.dart     # /api/v2/trips* & /api/v1/telemetry/*
│   │   │       ├── profile_api.dart        # /api/v1/users/*, /api/v1/vehicles/*
│   │   │       └── analytics_api.dart      # /api/v1/*/analytics, progress
│   │   │
│   │   ├── models/                         # DTOs (freezed, json_serializable)
│   │   │   ├── auth_dto.dart
│   │   │   ├── trip_dto.dart
│   │   │   ├── vehicle_dto.dart
│   │   │   └── [others]
│   │   │
│   │   ├── mappers/
│   │   │   ├── trip_mapper.dart            # DTO ↔ Domain model
│   │   │   ├── vehicle_mapper.dart
│   │   │   └── [others]
│   │   │
│   │   └── repositories_impl/              # Concrete implementations
│   │       ├── auth_repository_impl.dart
│   │       ├── trip_repository_impl.dart
│   │       └── [others]
│   │
│   ├── infrastructure/
│   │   ├── native/
│   │   │   ├── sensor_bridge.dart          # Method channel for Android/iOS
│   │   │   ├── ios_sensors.swift           # iOS sensor collection
│   │   │   └── android_sensors.kt          # Android sensor collection
│   │   │
│   │   ├── connectivity/
│   │   │   ├── connection_monitor.dart     # Online/offline state
│   │   │   └── backoff_provider.dart       # Retry scheduling
│   │   │
│   │   └── deep_link_handler.dart          # OAuth callback (custom scheme)
│   │
│   └── providers/                          # State Management (Riverpod)
│       ├── auth_provider.dart              # Auth state, session lifecycle
│       ├── trip_provider.dart              # Active trip, telemetry aggregation
│       ├── vehicle_provider.dart           # Vehicle catalog & profile
│       ├── sync_provider.dart              # Offline queue state
│       └── [others]
│
├── android/
│   ├── app/src/main/AndroidManifest.xml    # Permissions, foreground service
│   ├── app/src/main/kotlin/
│   │   └── com/autoxak/mobile/
│   │       ├── MainActivity.kt
│   │       ├── services/
│   │       │   └── RecordingForegroundService.kt
│   │       ├── sensors/
│   │       │   ├── SensorCollector.kt      # IMU/GPS aggregator
│   │       │   └── BatteryOptimizationHelper.kt  # Doze detection
│   │       └── methodchannel/
│   │           └── SensorMethodChannel.kt  # Receives data, forwards to Dart
│   │
│   ├── build.gradle                        # Kotlin config, target API 33+
│   └── proguard-rules.pro                  # R8 rules for flutter_web_auth_2, Dio
│
├── ios/
│   ├── Runner/Info.plist                   # UIBackgroundModes, permission strings
│   ├── Runner/GeneratedPluginRegistrant.h
│   ├── Runner/Runner.xcodeproj/
│   └── Pods/ (via CocoaPods)
│
├── pubspec.yaml                            # Dependencies, assets, flavors config
├── analysis_options.yaml                   # Linting rules
│
└── [test/, integration_test/]              # Widget & integration tests
```

### State Management (Riverpod)

```dart
// Active trip state (StreamNotifier)
final activeTripProvider = StreamNotifierProvider<ActiveTripNotifier, ActiveTrip?>(
  () => ActiveTripNotifier()
);

// Telemetry aggregation (watches sensor streams from native platform channel)
final telemetryStreamProvider = StreamProvider<TelemetryPoint>(
  (ref) {
    final sensors = ref.watch(sensorBridgeProvider);
    // Fuses IMU + GPS into unified TelemetryPoint stream @ variable rate
    return sensors.telemetryStream;
  }
);

// Offline sync queue (StreamNotifier)
final syncQueueProvider = StreamNotifierProvider<SyncQueueNotifier, List<PendingTrip>>(
  () => SyncQueueNotifier()
);

// Auth session (AsyncNotifier)
final authProvider = AsyncNotifierProvider<AuthNotifier, AuthSession?>(
  () => AuthNotifier()
);
```

### Routing (go_router)

```dart
// Deep link handling for Yandex OAuth callback
// Custom scheme: com.autoxak.mobile://oauth-callback?code=...&state=...
// Also handle standard https:// redirect if backend supports it

GoRouter(
  routes: [
    GoRoute(path: '/', builder: (ctx, state) => DashboardPage()),
    GoRoute(path: '/auth', builder: (ctx, state) => AuthPage()),
    GoRoute(path: '/trip/active', builder: (ctx, state) => ActiveTripPage()),
    GoRoute(path: '/trip/summary', builder: (ctx, state) => SummaryPage()),
    GoRoute(path: '/garage', builder: (ctx, state) => GaragePage()),
    GoRoute(path: '/history', builder: (ctx, state) => HistoryPage()),
    GoRoute(
      path: '/oauth-callback',
      builder: (ctx, state) => OAuthCallbackPage(state.extra as OAuthResult)
    ),
  ],
  redirect: (ctx, state) {
    // Redirect unauthenticated → /auth
    // Redirect authenticated + no vehicle → /garage
  }
)
```

### Dependency Injection (Riverpod)

```dart
// Secure storage (Keychain/EncryptedSharedPreferences)
final secureStorageProvider = Provider<SecureStorage>((ref) {
  return SecureStorageImpl();
});

// HTTP client (Dio with auth interceptor)
final dioClientProvider = Provider<Dio>((ref) {
  final auth = ref.watch(authProvider);
  return DioClientFactory.create(
    baseUrl: ref.read(envProvider).backendUrl,
    authInterceptor: AuthInterceptor(authProvider: ref),
  );
});

// Sensor bridge (native platform channel)
final sensorBridgeProvider = Provider<SensorBridge>((ref) {
  return SensorBridge(methodChannel: 'com.autoxak.mobile/sensors');
});

// SQLite DB (Drift)
final driftDbProvider = Provider<AppDatabase>((ref) {
  return AppDatabase();
});
```

### Design Tokens (FinTech Dark Cockpit - From `static/app.css` & PWA)

```dart
class AppTheme {
  // **Root & Surface Colors** (Exact from app.css:root + index.html)
  static const colorBgRoot = Color(0xFF121417);           // Root bg (#121417)
  static const colorBgCard = Color(0xFF1C1E22);           // Card bg (#1C1E22)
  static const colorBgElevated = Color(0xFF0B0F17);       // Elevated bg (from main.py --bg-root fallback)
  static const colorBgModal = Color(0xFF22252A);          // Modal bg (from main.py)
  static const colorBgCell = Color(0xFF2A2D34);           // Cell bg (from main.py)
  static const colorBgLimeDim = Color(0xFF262C1A);        // Lime-dim bg (from main.py)
  static const colorBgOLED = Color(0xFF000000);           // True Black (OLED safe, from main.py)
  
  // **Border Colors** (rgba from app.css)
  static const colorBorderSubtle = Color.fromARGB(20, 255, 255, 255);     // rgba(255,255,255,0.08)
  static const colorBorderCard = Color.fromARGB(18, 255, 255, 255);       // rgba(255,255,255,0.07) or 0.08
  
  // **Text Colors**
  static const colorTextPrimary = Color(0xFFFFFFFF);                      // #FFFFFF
  static const colorTextSecondary = Color(0xFF8C919B);                    // #8C919B
  
  // **Functional Accent Colors** (Exact from main.py ExtendedTripCalculationResult + app.css)
  static const colorAccentLime = Color(0xFFD2FA58);        // #D2FA58 (savings/smooth/primary CTA)
  static const colorAccentGreen = Color(0xFF4ADE80);       // #4ADE80 (status: OK, positive delta)
  static const colorAccentYellow = Color(0xFFFACC15);      // #FACC15 (status: Caution, warning)
  static const colorAccentBlue = Color(0xFF38BDF8);        // #38BDF8 (road bumps/suspension)
  static const colorAccentRed = Color(0xFFF87171);         // #F87171 (harsh maneuver/stop, negative delta)
  
  // **Typography** (From app.css + index.html, system fonts)
  static const fontFamilySans = 'SF Pro Display';          // -apple-system fallback: BlinkMacSystemFont, SF Pro Text, Inter, system-ui
  
  // **Radius** (From main.py + app.css)
  static const radiusMD = 16.0;    // --radius-md: 16px
  static const radiusLG = 22.0;    // --radius-lg: 22px
  static const radiusXL = 26.0;    // --radius-xl: 26px
  
  // **Typography Scale** (From index.html + login.html, responsive)
  static TextTheme textTheme = TextTheme(
    headlineLarge: TextStyle(fontSize: 46, fontWeight: FontWeight.w700, color: colorTextPrimary, letterSpacing: -0.3),  // Brand title
    headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
    headlineSmall: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    titleLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
    bodyLarge: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),    // Primary button text
    bodyMedium: TextStyle(fontSize: 14),
    bodySmall: TextStyle(fontSize: 13),
    labelSmall: TextStyle(fontSize: 12.5),
  );
  
  // **Font Features** (Critical for numeric displays per design)
  static const FontFeature tabulerFigures = FontFeature.tabularFigures();  // For all live counters, timers, currency, distance, fuel
}
```

---

## 5. Offline SQLite Sync Strategy

### Chunk-Based Upload (v2 Recommended)

**Advantages:**
- Smaller network payloads (1–1000 points per chunk, ~1–10 KB each)
- Resume from exact chunk number on network interruption
- Parallelizable uploads (future optimization)
- Idempotent chunk hashes prevent duplicates

**Flow:**
1. **On trip start:** Call `/api/v2/trips` → creates trip record (idempotent)
2. **During recording:** Buffer GPS + motion points in memory/SQLite
3. **Every ~30 sec or when buffer size > 500 points:** Upload chunk to `/api/v2/trips/{trip_id}/chunks/{sequence}`
   - Compute SHA-256 hash of chunk JSON
   - Retry with exponential backoff on network failure
   - Persist chunk locally until server 200 OK
4. **On trip finish:** Capture `ended_at_ms`, upload remaining chunks, then POST `/api/v2/trips/{trip_id}/complete`
   - Server validates all chunks 0..chunk_count-1 exist
   - Server calls fuel prediction and returns `fuel_estimate`
5. **On sync completion:** Delete local chunks, update trip status = SYNCED

### Monolithic Upload (v1 Fallback)

**For offline or single-shot scenarios:**
1. Record full trip locally (all telemetry + raw GPS/motion in SQLite)
2. On network connectivity or manual "sync" action: POST to `/api/v1/telemetry/session`
3. If 200 OK: Save result, credit balance, delete local copy
4. If error: Retry with exponential backoff

**Advantages:**
- Simple, single request
- Works offline indefinitely (buffer in SQLite)
- No server-side orchestration needed

---

## 6. Minimal Backend Adjustments

## 6. OAuth Protection: Mobile + Web Coexistence (No Regression)

**Current Flow (Web PWA):**
- Yandex OAuth redirects to `https://autoxak.ru/api/v1/auth/yandex/callback?code=...&state=...`
- Backend returns HTML bridge that sets JWT in localStorage + redirects to `/`

**Why the previous design was broken:**
Two fatal errors, now corrected:
1. Appending `&redirect_uri=com.autoxak.mobile://oauth-callback` to the Yandex authorize URL causes Yandex to reject the request (unregistered / duplicate `redirect_uri`) and the HTTPS callback at `/api/v1/auth/yandex/callback` is never reached.
2. Returning `200 OK` JSON from `/api/v1/auth/yandex/callback` for mobile does nothing — `ASWebAuthenticationSession` / Chrome Custom Tabs only close and hand control back to Flutter when they receive an **HTTP `302` redirect** to the registered custom scheme URI.

**Correct Design: State-Marked Redirect + Short-Lived Exchange Code**

**Zero changes to:**
- `YANDEX_REDIRECT_URI` env var (stays `https://autoxak.ru/api/v1/auth/yandex/callback`)
- Yandex Console registered redirect URIs
- Web PWA login path (HTML bridge returned unchanged when `state.client` is absent)

**New backend additions (minimal, additive):**
- `state` JWT gains optional `client: "mobile"` claim
- When `state.client == "mobile"`: after Yandex code exchange + guest merge, store a short-lived (60 s) single-use `exchange_code` (UUID) in Redis (with in-memory dict fallback when Redis is absent for tests), then respond with **HTTP `302 Found`** to `com.autoxak.mobile://oauth-callback?code=<exchange_code>`
- New endpoint: `POST /api/v1/auth/mobile/exchange` — accepts `{"code": "<exchange_code>"}`, redeems single-use code, returns `{token, user_id, car_id, is_guest, name}` over HTTPS. JWT never appears in OS URL/app-switcher logs.

**Exact Mobile Flow (5 Steps):**
```
Mobile app:
  1. POST /api/v1/auth/yandex/login
     Headers: Authorization: Bearer <guest_token>  (optional, for guest merge)
     → Backend embeds client="mobile" and guest_id in signed state JWT
     → Returns: {url: "https://oauth.yandex.ru/authorize?client_id=...
                       &redirect_uri=https://autoxak.ru/api/v1/auth/yandex/callback
                       &state=eyJ...client:mobile..."}
     NOTE: redirect_uri points to the HTTPS backend — unchanged from web flow

  2. Mobile opens flutter_web_auth_2.authenticate(url, callbackUrlScheme: "com.autoxak.mobile")
     → System browser / Chrome Custom Tabs opens Yandex authorization page

  3. User logs in with Yandex
     → Yandex redirects to: https://autoxak.ru/api/v1/auth/yandex/callback?code=...&state=eyJ...
     → Backend decodes state JWT → sees client="mobile"
     → Completes Yandex code exchange, resolves user, runs guest merge
     → Stores exchange_code = UUID (60 s TTL) in Redis/memory mapped to {token, user_id, ...}
     → Returns HTTP 302 → com.autoxak.mobile://oauth-callback?code=<exchange_code>

  4. flutter_web_auth_2 intercepts the 302 custom scheme redirect
     → System browser closes, control returns to Flutter
     → Flutter receives callbackUrl = "com.autoxak.mobile://oauth-callback?code=<exchange_code>"

  5. Flutter calls:
     POST /api/v1/auth/mobile/exchange
     Body: {"code": "<exchange_code>"}
     → Backend redeems single-use code (deletes from store immediately)
     → Returns: {token, user_id, car_id, is_guest, name}
     → Flutter stores JWT in flutter_secure_storage (Keychain/EncryptedSharedPreferences)
     → Navigate to dashboard
```

**Exact Web PWA Flow (unchanged):**
```
Web PWA:
  1. POST /api/v1/auth/yandex/login (no Bearer token, no guest merge)
     → Backend embeds no client field in state JWT
     → Returns: {url: "https://oauth.yandex.ru/authorize?...&state=eyJ..."}

  2. PWA navigates to Yandex authorize URL

  3. User logs in with Yandex
     → Yandex redirects to: https://autoxak.ru/api/v1/auth/yandex/callback?code=...&state=eyJ...
     → Backend decodes state JWT → sees no client field (web path)
     → Returns existing HTML bridge (sets localStorage, redirects to /)

  4. Session.js restores session → dashboard
```

**Security properties:**
- JWT never appears in a URL, OS URL log, or app switcher
- Exchange code is UUID, single-use, expires in 60 s
- Redis unavailability (dev/test): in-memory dict fallback with the same TTL semantics
- Guest merge is atomic at step 3 (inside the Yandex callback handler, same as today)

**New endpoint summary:**

| Endpoint | Method | Auth | Request | Response |
|---|---|---|---|---|
| `/api/v1/auth/mobile/exchange` | POST | None | `{"code": "<exchange_code>"}` | `{token, user_id, car_id, is_guest, name}` |

---

## 7. Offline Sync & Recovery Protocol

### Scenario 1: Network During Recording

```
App records → Internet drops → App buffers to SQLite → Internet returns
→ Background sync automatically drains queue → Trip credited, balance updated
```

**Implementation:**
- Monitor `connectivity_plus` for network state changes
- On `onlineStateChanged` event: Trigger `SyncQueueNotifier.sync()`
- Exponential backoff on retry failures (capped at 10 min between retries)

### Scenario 2: App Killed During Recording

```
Recording active → Phone out of battery / OS force-kill app
→ App relaunched → Detect active_trip in SQLite (< 12h old)
→ Prompt user: "Resume trip?" vs "Discard?"
→ If resume: Restore in-trip HUD, continue recording, then sync
```

**Implementation:**
- On app launch: Check SQLite `active_trip` table
- If session exists and age < 12 hours:
  - Show snackbar/alert: "Resuming trip from {time}. Continue?"
  - If "Yes": Restore session_id, counters, telemetry, resume sensor listeners
  - If "No" or timeout: Discard, clear `active_trip`

### Scenario 3: Offline Completion

```
Trip finalized while offline → Payload saved to pending_trips → User sees "Syncing..."
→ When online: Auto-sync drains queue → Trip credited
```

**Implementation:**
- On offline trip completion: Save to SQLite `pending_trips` with `status = PENDING`
- Show summary with "Pending sync" badge
- Background sync automatically sends payload on network return
- Update summary badge when status = SYNCED

---

## 8. Compile-Time Flavors (dev / prod)

### Configuration

**dev (Local/Staging Backend):**
```dart
// env.dart
class AppEnvironment {
  static const flavor = 'dev';
  static const backendUrl = 'http://localhost:8000';
  static const yandexClientId = '';  // Disabled for demo
  static const enableDemoSimulator = true;
}
```

**prod (https://autoxak.ru):**
```dart
// env.dart
class AppEnvironment {
  static const flavor = 'prod';
  static const backendUrl = 'https://autoxak.ru';
  static const yandexClientId = '[PROD_CLIENT_ID]';
  static const enableDemoSimulator = false;
}
```

**Build:**
```bash
# Dev build (iOS)
flutter build ios --dart-define=FLAVOR=dev --debug

# Prod build (iOS)
flutter build ipa --release --dart-define=FLAVOR=prod

# Android equivalents
flutter build apk --release --dart-define=FLAVOR=prod
flutter build appbundle --release --dart-define=FLAVOR=prod
```

**Demo Simulator (dev-only):**
- Compile-time guard: `if (const bool.fromEnvironment('ENABLE_DEMO_SIMULATOR')) { ... }`
- Injected synthetic GPS + IMU telemetry (realistic 50 Hz / 1 Hz timing)
- Realistic trip durations, smooth driving pattern
- Shows playback UI controls (start/pause/stop/speed)
- Zero presence in prod builds

---

## 9. Execution Breakdown (Milestones 1–5)

### Milestone 1 — Project Scaffold, Typed API Layer & Auth
- **Deliverables:**
  - Flutter project init with Riverpod + go_router + Drift + Dio
  - `pubspec.yaml` with all dependencies (locked versions)
  - Flavors config (dev/prod) in `build.gradle` + `.xcconfig`
  - Secure storage setup (flutter_secure_storage)
  - Typed DTOs (freezed, json_serializable) for all API responses
  - Auth repository + OAuth flow (flutter_web_auth_2 integration)
  - Guest mode & session merge logic
  - Unit tests for auth (mocked API)
  - **Files:** ~15 new dart/kotlin/swift files, 2000+ lines total

### Milestone 2 — Native Sensor Pipeline, Background Services & SQLite Queue
- **Deliverables:**
  - Android: `RecordingForegroundService.kt`, `SensorCollector.kt`
  - iOS: Swift extensions to `CMMotionManager` / `CLLocationManager`
  - Dart: `SensorBridge` (MethodChannel) + sensor repository
  - SQLite schema init + migrations (Drift)
  - Bounded buffering (100 ms memory, flush to disk every 2 sec)
  - Chunk builder with SHA-256 hashing
  - Offline sync engine (exponential backoff, connectivity monitoring)
  - Crash recovery: detect + restore `active_trip` on app relaunch
  - Unit tests for sensor fusion, buffering, hashing
  - **Files:** ~20 new files (Kotlin, Swift, Dart), 3500+ lines total

### Milestone 3 — Full UI, Safety HUD & Dev Simulator
- **Deliverables:**
  - 7 screens (Auth, Dashboard, Active Trip, Summary, Garage, History, Analytics)
  - Design tokens & shared widget library
  - Theme application (FinTech Dark Cockpit colors)
  - Permission onboarding modal sequence
  - Swipe-to-Stop safety gesture (custom GestureDetector)
  - Live counters + status indicators
  - Offline queue sync badge + status pills
  - Dev-only simulator (compile-time gated)
  - Widget tests for primary user journeys (~10 tests)
  - **Files:** ~15 new dart files, 4000+ lines total

### Milestone 4 — End-to-End Integration, Contract Tests & Hardening
- **Deliverables:**
  - API contract tests (validate DTOs against live OpenAPI schema)
  - Full mobile test suite (`flutter test`) — 50+ unit tests
  - Static analysis pass: `flutter analyze --fatal-infos`
  - Android & iOS build validation (debug + release APK / IPA)
  - Verify backend `pytest` suite remains 100% green (no regressions)
  - Integration test: Real trip end-to-end (record → sync → credit)
  - Performance profiling (startup time, memory footprint)
  - **Files:** ~8 test files, 1500+ lines total

### Milestone 5 — Documentation & Field-Test Protocol
- **Deliverables:**
  - `mobile/README.md` — Setup, flavors, signing, TestFlight / RuStore / APK release
  - `mobile/CLAUDE.md` — Architecture invariants, commands for future sessions
  - `mobile/FIELD_TEST_CHECKLIST.md` — 15+ minute locked-screen protocol
  - Code comments & inline documentation
  - Jira/GitHub issue templates
  - **Files:** 3 markdown docs, 150+ lines total

---

## 10. Testing Strategy

### Unit Tests (Riverpod, Drift, API DTOs)
```bash
flutter test --coverage
# Target: >80% line coverage for critical paths (auth, sync, sensor fusion)
```

### Widget Tests (UI Responsiveness, Accessibility)
```bash
flutter test integration_test/main.dart
# Test: Swipe gesture, permission modals, offline badge visibility across screen sizes
```

### Integration Tests (Real Backend)
```bash
# Point to staging backend, run full trip cycle
flutter drive --target=integration_test/full_trip_e2e.dart
```

### Manual Field Testing
- Real iOS device (iPhone 11+) with locked screen, 15+ min drive
- Real Android device (SM-A12+) with Doze mode simulation
- Cross-check raw telemetry in backend logs against OBD-II device
- Verify no data loss on app crash mid-recording

---

## 11. Known Constraints & Caveats

### iOS Safari (PWA) vs Native App
- **PWA limitation:** `DeviceMotionEvent` throttled/suspended with screen locked
- **Native app:** `CMMotionManager` runs continuously on background OperationQueue
- **Migration:** Users must install and authenticate in native app; existing PWA trips remain on web

### Android OEM Battery Optimization
- **Doze mode:** May suppress sensors unless app added to allowlist
- **Mitigation:** Show battery optimization guidance modal, link to system settings
- **Platforms affected:** Xiaomi MIUI, Samsung One UI, Huawei EMUI, others
- **Testing:** Use `Battery Saver` on Pixel emulator to simulate Doze

### GPS Accuracy Variance
- **Urban canyons:** Accuracy may exceed 50 m; backend flags as "low quality"
- **Rural/highway:** Typically 5–15 m
- **Validation:** Backend requires accuracy ≤ 50 m for "usable" interval; partial coverage preserved

### 24-Hour Recording Limit
- **Hard limit:** `MAX_SESSION_MS = 24 * 60 * 60 * 1000` milliseconds
- **Enforcement:** Client-side auto-finalize, server-side validation on completion
- **UX:** Show warning at 23 hours, final prompt at 24 hours

---

## 12. Regression Test Strategy

### Backend pytest (Must Remain 100% Green)
```bash
pytest --cov=app tests/ -v
# Expected: 205+ tests pass, no regressions
```

### PWA Smoke Test (Browser E2E)
```bash
# Verify existing PWA routes still work
npm run test:browser  # or equivalent in tests/browser/*.cjs
```

### API Compatibility Matrix

| Endpoint | PWA | Mobile v1 | Mobile v2 | Status |
|---|---|---|---|---|
| `/api/v1/auth/guest` | ✓ | ✓ | ✓ | Unchanged |
| `/api/v1/telemetry/session` | ✓ | ✓ | ✓ | Unchanged |
| `/api/v1/telemetry/preview` | ✓ | ✓ | ✓ | Unchanged |
| `/api/v2/trips` | — | ✓ | ✓ | New (additive) |
| `/api/v2/trips/{id}/chunks/{seq}` | — | ✓ | ✓ | New (additive) |
| All `/api/v1/users/*` | ✓ | ✓ | ✓ | Unchanged |

---

## Appendix: Technology Stack

### Core
- **UI Framework:** Flutter 3.19+ (stable channel)
- **Language:** Dart 3+ (sound null-safety)
- **State Management:** Riverpod (StreamNotifier, AsyncNotifier)
- **Routing:** go_router (declarative, deep link support)
- **HTTP:** Dio (interceptors for auth retry, timeout handling)
- **Local DB:** Drift (async, type-safe, migrations)
- **Secure Storage:** flutter_secure_storage (Keychain/EncryptedSharedPreferences)

### Platform-Specific
- **Android:** Kotlin 1.9+, AndroidX, Material 3
  - Sensors: `SensorManager`, `LocationManager` or `FusedLocationProviderClient`
  - ForegroundService: `androidx.core.content.ContextCompat`
- **iOS:** Swift 5.9+, Xcode 15+
  - Sensors: `CMMotionManager`, `CLLocationManager`
  - Background: UIBackgroundModes + Info.plist

### Testing
- **Unit:** `flutter test` + Mockito
- **Widget:** `flutter_test` + WidgetTester
- **Integration:** `integration_test/` + real backend

### Code Quality
- **Linting:** `flutter_lints` (strict)
- **Analysis:** `flutter analyze --fatal-infos`
- **Formatting:** `dart format lib/`
- **Coverage:** `lcov` / `codecov` integration

---

## Sign-Off

**This Architecture Plan is complete and ready for review.**

Once approved ("Approved, proceed to Milestone 1"), implementation will begin with:
1. Project initialization (Milestone 1)
2. Sequential implementation through Milestones 2–5
3. Comprehensive testing at each step
4. No code committed before this plan is approved

---

## Revision Log — Phase 0 Review Fixes (v1.2)

### Fix 1: Gyroscope units contradiction — RESOLVED (v1.1)
- **Previous error:** Section 1 said `gx, gy, gz` in `degrees/s`; Section 2 said `rad/s`
- **Correct answer:** Native iOS (`CMMotionManager`) and Android (`TYPE_GYROSCOPE`) both emit **rad/s**; the browser `DeviceMotionEvent.rotationRate` emits **degrees/s** (confirmed from `static/index.html` lines 1557–1559 and `app/schemas/recordings.py` MotionPoint field definitions)
- **Fix applied:** Native layer converts `rad/s → degrees/s` before sending to Dart: `val_deg = raw_rad * 57.2958`. Wire format is **degrees/s**.

### Fix 2: Web PWA Yandex OAuth — REDESIGNED (v1.1 flawed, v1.2 correct)
- **v1.1 error:** Proposed appending `&redirect_uri=...` to Yandex authorize URL (rejected by Yandex), and returning JSON 200 from callback (ignored by `ASWebAuthenticationSession`/Chrome Custom Tabs).
- **v1.2 correct design:**
  1. Backend's `YANDEX_REDIRECT_URI` and Yandex Console registrations are unchanged
  2. Backend embeds `client=mobile` in signed `state` JWT
  3. `flutter_web_auth_2.authenticate(url, callbackUrlScheme: "com.autoxak.mobile")` opens system browser with the unmodified Yandex authorize URL
  4. Yandex redirects back to the HTTPS backend callback
  5. Backend sees `state.client == "mobile"` → creates short-lived (60 s) single-use `exchange_code` in Redis/memory → responds with **HTTP `302`** to `com.autoxak.mobile://oauth-callback?code=<exchange_code>`
  6. `flutter_web_auth_2` intercepts custom scheme 302 → browser closes → Flutter receives callback URL
  7. Flutter calls `POST /api/v1/auth/mobile/exchange {"code": "..."}` → receives JWT securely over HTTPS. JWT never appears in OS URL logs.
  8. Web PWA path: callback returns HTML bridge unchanged when `state.client` absent

### Fix 3: SQLite write amplification — REDESIGNED (v1.1)
- Added bounded in-memory buffer + immutable chunk rows; `active_trip_chunks` table schema added

### Fix 4: v1 vs v2 API split-brain — CLARIFIED (v1.1)
- v2 API: raw storage only, `savings_status = "unavailable"`, no balance credit
- v1 API: DSP pipeline + balance credit atomically
- Canonical contract: v2 during recording for durability; v1 on completion for credit

### Fix 5: 4xx error handling — CORRECTED (v1.1)
- 401 → PENDING + re-auth; 409 → FAILED_PERMANENT; 400/422 → FAILED_PERMANENT; 5xx → PENDING with backoff; 200 → SYNCED

### Fix 6: Platform accuracy corrections — APPLIED (v1.1)
- `POST_NOTIFICATIONS` corrected to API 33+; `/register` and `/login` confirmed from code; color tokens extracted from `static/app.css`

### Fix 7: iOS CoreMotion units, gravity & sign (v1.2 — NEW)
- **v1.1 error:** Said `CMMotionManager` emits m/s², and `motion.userAcceleration` includes gravity
- **Facts:**
  - `CMMotionManager` uses **g-units** (not m/s²); must multiply by `9.80665` to get m/s²
  - `motion.userAcceleration` **excludes** gravity; `motion.gravity` is the gravity component
  - iOS sign is **inverted** vs Android (face-up flat = `{0, 0, -1.0 g}` on iOS, `+9.80665 m/s²` on Android)
- **Fix applied:** iOS Swift snippet now reads:
  ```swift
  let totalGx = -(motion.gravity.x + motion.userAcceleration.x) * 9.80665
  let gx = motion.rotationRate.x * (180.0 / .pi)
  ```

### Fix 8: TelemetryBuffer.flush() missing telemetryBuffer.clear() (v1.2 — NEW)
- Added `telemetryBuffer.clear()` alongside `gpsBuffer.clear()` and `motionBuffer.clear()`

### Fix 9: v1 completion — session_id UUID + raw_recording guidance (v1.2 — NEW)
- Documented that `session_id` must be a valid RFC4122 UUID
- When v2 chunks already uploaded, avoid duplicating full `raw_recording` in v1 request; v2 is the durable store; `sampling_stride` guidance for long trips

---

**Document Status:** v1.2 — All issues from Phase 0 Reviews v1.1 and v1.2 addressed  
**Last Updated:** Phase 0 Review v1.2  
**Next Step:** Explicit "Approved, proceed to Milestone 1" required from user
