# Phase 0 Review — All 6 Issues Fixed

**Document:** `mobile/ARCHITECTURE_PLAN.md` (v1.1, 1273 lines)  
**Source verification:** `app/`, `static/`, `docs/` fully reconciled against live code

---

## Fix 1: Gyroscope & IMU Units Contradiction — Resolved

**Root cause:** Browser `DeviceMotionEvent` emits `degrees/s`; native iOS/Android emit `rad/s`. Earlier text conflated the two.

**Evidence:**
- `static/index.html` lines 1557–1559: `gx:...rot.beta, gy:...rot.gamma, gz:...rot.alpha` — `rotationRate` in JS is **degrees/s**
- `app/schemas/recordings.py` `MotionPoint.gx/gy/gz`: no-unit fields (the docs describe them in the wire format, which must be degrees/s to match the browser convention)
- `app/core/dsp/alignment.py` takes only `raw_ax/ay/az` and `speeds_mps`; gyro not used by DSP, so the unit issue is about documentation consistency and sensor logging fidelity

**Fix applied:**
- Section 1 motion schema: `gx, gy, gz` annotated as `**degrees/s**`
- Section 2 native specs: Android `TYPE_GYROSCOPE` and iOS `CMMotionManager.gyroData` both emit `rad/s` → **convert in native layer** before passing to Dart: `val_deg = raw_rad * 57.2958`
- Gravity: Both platforms should send raw acceleration **including gravity**; set `acceleration_includes_gravity: true`. Backend's `IMUAlignmentService` extracts gravity vector from stationary intervals internally.
- Explicit Kotlin + Swift code snippets added showing the conversion

---

## Fix 2: Web PWA Yandex OAuth — Redesigned (Zero PWA Regression)

**Root cause:** Proposed changing global `YANDEX_REDIRECT_URI` env var and returning JSON everywhere, which would break the web PWA's HTML bridge on the single shared backend.

**Evidence:** `app/api/auth.py` line 196 shows `_resolve_redirect_uri()` uses a single `YANDEX_REDIRECT_URI` env var. The HTML bridge in `_build_session_bridge_html()` (line 276) is what the web PWA relies on.

**Redesigned flow (zero backend env var changes):**
- Keep `YANDEX_REDIRECT_URI` pointing to `https://autoxak.ru/api/v1/auth/yandex/callback`
- Mobile adds `client=mobile` to the `state` JWT claims when calling `/api/v1/auth/yandex/login`
- Mobile `flutter_web_auth_2` appends custom scheme to `redirect_uri` parameter
- `/api/v1/auth/yandex/callback` reads `state` JWT: if `client=mobile` → return JSON `{token, user_id, ...}`, else → return existing HTML bridge (web unchanged)
- **One conditional branch in `yandex_oauth_callback`; zero web code changes; zero env var changes**

---

## Fix 3: SQLite Write Amplification — Redesigned

**Root cause:** Previous schema stored `motion_samples TEXT` as a JSON blob in `active_trip` and updated it every 20 ms (50 writes/sec × full JSON rewrite).

**Fix: Bounded in-memory buffer + immutable chunk rows**
- Ring buffer in Dart: max 500 points (~50 KB RAM)
- Flush to new `active_trip_chunks` table every 10–15 seconds or at 500 points
- Each flush = **one transactional INSERT** (immutable row), never an UPDATE of a JSON blob
- Live counters (distance, bumps) are scalar columns updated on each flush
- Crash safety: at most 10–15 seconds of data in unflipped memory
- New `active_trip_chunks` table schema added; `TelemetryBuffer` Dart pseudocode included

---

## Fix 4: v1 vs v2 Split-Brain — Canonical Contract

**Root cause:** Plan said v2 is "primary" but state machine used v1 for upload; left unclear which one credits balance.

**Verified from live code:**
- `app/api/recordings.py` `complete_trip()`: stores raw data, runs fuel prediction, returns `savings_status: "unavailable"`. **Does NOT modify `user.total_savings_rub` or any balance field.**
- `app/main.py` `process_telemetry_session()` (lines 948–981): explicitly writes `user.total_savings_rub`, `user.total_trips`, `user.total_distance_km`, `user.total_fuel_saved_liters`. **This is where balance is credited.**

**Canonical mobile recording contract (documented in Section 3):**
1. During recording → upload raw chunks to v2 API (durable storage)
2. On trip completion → POST `telemetry_stream + raw_recording` to `/api/v1/telemetry/session` to trigger DSP and credit balance
3. v2 for data safety; v1 for financial credit and smoothness score
4. This matches exactly what the PWA does (IndexedDB draft → v1 POST on finish)

---

## Fix 5: 4xx Error Handling — Corrected State Machine

**Root cause:** 4xx was silently marked SYNCED, losing the distinction between permanent validation failures, auth failures, and conflict errors.

**Corrected state machine:**
- `401` → `PENDING`, pause queue, re-auth flow, retry after login
- `409` → inspect server state, `FAILED_PERMANENT` if truly conflicting
- `400` / `422` → `FAILED_PERMANENT`, save `last_error` detail, never retry, show to user
- `5xx` / network → `PENDING`, exponential backoff (2^n sec, capped 600 s)
- `200 OK` only → `SYNCED`

New `pending_trips.status` values: `PENDING`, `UPLOADING`, `SYNCED`, `FAILED_PERMANENT`  
New `pending_trips.last_error TEXT` column for error display

---

## Fix 6: Platform Accuracy Corrections — All Applied

| Item | Was | Correct | Evidence |
|---|---|---|---|
| `POST_NOTIFICATIONS` API level | API 31+ | API 33+ (Android 13) | Android developer docs |
| `/register` endpoint | Listed (questionable) | Confirmed: `app/api/auth.py` line 122 | Direct code read |
| `/login` endpoint | Listed (questionable) | Confirmed: `app/api/auth.py` line 147 | Direct code read |
| `colorBgRoot` | `#05070C` | `#121417` | `static/app.css` `:root { --bg-root:#121417; }` |
| Primary CTA color | `#3B82F6` (blue) | `#D2FA58` (lime) | `static/index.html` `.btn-lime-primary` |

Color tokens extracted exactly from `static/app.css` `:root` and `static/index.html` inline styles, with per-token source annotations.

---

## Status

- `mobile/ARCHITECTURE_PLAN.md`: **v1.1, 1273 lines**
- All 6 review issues addressed and verified against live repository
- Zero regressions to backend or PWA
- **Approval gate still in place**

**Next step:** "Approved, proceed to Milestone 1"
