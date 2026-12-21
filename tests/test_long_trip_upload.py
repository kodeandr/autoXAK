"""Regressions for the real iPhone upload path.

Production saw a 19-minute trip finish with
`FINISH POST /api/v1/telemetry/session Status=422 (17770.50ms)` and a 4.76 MB
response. Two independent defects produced it:

1. The browser's finish-path sanitiser pushed every sample after a duplicate
   timestamp another +1 s, so a 19-minute trip ended ~7.6 hours past
   `raw_recording.ended_at_ms` and failed the interval validator.
2. FastAPI's default 422 handler echoed the whole request body back as `input`,
   which cost seconds of CPU and megabytes of transfer.

These tests pin both, plus the gzip upload that makes a long trip survivable on
a mobile uplink.
"""
import gzip
import json
import time

import pytest

from app.models.telemetry import TripSessionPayload



def long_trip_payload(user_id: str, minutes: int = 20, hz: float = 25.0) -> dict:
    """A realistic phone recording: 25 Hz telemetry plus 1 Hz raw GPS/motion.

    A 20-minute trip at 25 Hz is 30 000 telemetry points, the size that broke
    the production upload.
    """
    duration_s = minutes * 60
    start_ms = 1_766_000_000_000
    step_ms = int(1000 / hz)

    stream = []
    for i in range(int(duration_s * hz)):
        stream.append({
            "t": round((start_ms + i * step_ms) / 1000, 3),
            "ax": 0.1, "ay": 0.0, "az": 9.81,
            "gx": 0.0, "gy": 0.0, "gz": 0.0,
            "speed": 12.5, "lat": 55.75, "lon": 37.61,
        })

    gps, motion = [], []
    for i in range(duration_s):
        ts = start_ms + i * 1000
        gps.append({
            "timestamp_ms": ts, "latitude": 55.75 + i * 1e-5, "longitude": 37.61,
            "speed_mps": 12.5, "speed_source": "gps", "accuracy_m": 8.0,
        })
        motion.append({
            "timestamp_ms": ts, "event_timestamp_ms": float(i * 1000),
            "ax": 0.1, "ay": 0.0, "az": 9.81, "gx": 0.0, "gy": 0.0, "gz": 0.0,
            "acceleration_includes_gravity": False, "interval_ms": 40.0,
        })

    return {
        "session_id": f"long-trip-{minutes}m-{start_ms}",
        "user_id": user_id,
        "car_id": "haval_jolion_15t",
        "telemetry_stream": stream,
        "raw_recording": {
            "started_at_ms": start_ms,
            "ended_at_ms": start_ms + duration_s * 1000,
            "gps": gps, "motion": motion,
            "permissions": {"motion": "granted", "geolocation": "granted"},
            "device": {"app_version": "2.0.0",
                       "user_agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X)"},
            "end_reason": "user",
        },
    }


def old_sanitizer(stream: list) -> list:
    """The pre-fix browser repair, kept so the regression cannot come back."""
    prev_t = stream[0]["t"]
    for i in range(1, len(stream)):
        dt = stream[i]["t"] - prev_t
        if not (0.002 <= dt <= 1.0):
            stream[i]["t"] = prev_t + 1.0
        prev_t = stream[i]["t"]
    return stream


def new_sanitizer(payload: dict) -> dict:
    """Mirror of AutoXAKOfflineStore.sanitizeTelemetryPayload in static/offline_store.js."""
    min_dt, max_dt = 0.002, 1.0
    stream = payload["telemetry_stream"]
    raw = payload.get("raw_recording")
    start_s = raw["started_at_ms"] / 1000 if raw else (stream[0]["t"] if stream else 0.0)
    end_s = raw["ended_at_ms"] / 1000 if raw else (stream[-1]["t"] if stream else start_s)
    if not end_s > start_s:
        end_s = start_s + max(min_dt, (stream[-1]["t"] if stream else start_s) - start_s)

    previous = None
    for point in stream:
        t = point["t"]
        if previous is None:
            point["t"] = t
            previous = t
            continue
        if t <= previous:
            point["t"] = previous + min_dt
        elif t - previous > max_dt:
            point["t"] = previous + max_dt
        previous = point["t"]

    if stream and stream[0]["t"] < start_s:
        shift = start_s - stream[0]["t"]
        for point in stream:
            point["t"] += shift

    first, last = stream[0]["t"], stream[-1]["t"]
    room = max(0.0, end_s - start_s)
    if last - first > room or last > end_s:
        span = last - first
        scale = min(1.0, room / span) if span > 0 else 0.0
        for point in stream:
            point["t"] = start_s + (point["t"] - first) * scale
        prev = None
        for point in stream:
            if prev is not None and point["t"] <= prev:
                point["t"] = prev + min_dt
            prev = point["t"]

    if raw:
        low, high = round(start_s * 1000), round(end_s * 1000)
        for key in ("gps", "motion"):
            if not raw.get(key):
                continue
            previous = low - 1
            write = 0
            points = raw[key]
            for read in range(len(points)):
                point = points[read]
                value = point["timestamp_ms"]
                if value <= previous:
                    value = previous + 1
                if value > high:
                    continue
                point["timestamp_ms"] = value
                previous = value
                points[write] = point
                write += 1
            del points[write:]
        for point in raw.get("gps", []):
            speed = point.get("speed_mps")
            point["speed_mps"] = speed
            point["speed_source"] = "missing" if speed is None else "gps"
    return payload


def with_duplicate_timestamps(payload: dict, every: int) -> dict:
    """iOS delivers devicemotion bursts with identical Date.now() values."""
    stream = payload["telemetry_stream"]
    for i in range(every, len(stream), every):
        stream[i]["t"] = stream[i - 1]["t"]
    return payload


# --------------------------------------------------------------- sanitiser


def test_old_sanitiser_cascades_past_the_recording_window():
    """The production defect, pinned: one duplicate drifts the trip by hours."""
    payload = with_duplicate_timestamps(long_trip_payload("u"), 50)
    raw = payload["raw_recording"]
    old_sanitizer(payload["telemetry_stream"])
    overshoot_ms = payload["telemetry_stream"][-1]["t"] * 1000 - raw["ended_at_ms"]
    assert overshoot_ms > 3600_000, (
        f"expected the old repair to drift hours past the trip, got {overshoot_ms} ms"
    )


@pytest.mark.parametrize("every", [10**9, 50, 20, 10, 3])
def test_new_sanitiser_keeps_the_timeline_inside_the_recording(every):
    payload = with_duplicate_timestamps(long_trip_payload("u"), every)
    raw = payload["raw_recording"]
    new_sanitizer(payload)
    times = [point["t"] for point in payload["telemetry_stream"]]
    assert all(b > a for a, b in zip(times, times[1:])), "timestamps must strictly increase"
    assert times[0] * 1000 >= raw["started_at_ms"] - 1
    assert times[-1] * 1000 <= raw["ended_at_ms"] + 1, (
        f"tail landed {(times[-1]*1000 - raw['ended_at_ms']):.0f} ms past the trip"
    )


def test_new_sanitiser_shifts_a_stream_that_starts_before_the_recording():
    """A restored draft can predate started_at_ms while its tail stays inside."""
    payload = long_trip_payload("u")
    raw = payload["raw_recording"]
    raw["started_at_ms"] += 5_000          # recording "starts" 5 s after the stream
    new_sanitizer(payload)
    first = payload["telemetry_stream"][0]["t"] * 1000
    assert first >= raw["started_at_ms"] - 1, f"stream starts {first - raw['started_at_ms']:.0f} ms early"
    TripSessionPayload.model_validate(payload)


def test_new_sanitiser_drops_raw_points_that_cannot_fit():
    """Collapsing overflow points onto the ceiling used to create duplicates."""
    payload = long_trip_payload("u")
    raw = payload["raw_recording"]
    # 1 Hz points but only a 100 s window: most cannot fit.
    raw["ended_at_ms"] = raw["started_at_ms"] + 100_000
    new_sanitizer(payload)
    stamps = [point["timestamp_ms"] for point in raw["gps"]]
    assert all(b > a for a, b in zip(stamps, stamps[1:])), "raw timestamps must strictly increase"
    assert all(raw["started_at_ms"] <= stamp <= raw["ended_at_ms"] for stamp in stamps)


def test_new_sanitiser_repairs_a_legacy_speed_source():
    """An old queued record can carry speed_source that contradicts speed_mps."""
    payload = long_trip_payload("u")
    payload["raw_recording"]["gps"][5]["speed_source"] = "derived"
    payload["raw_recording"]["gps"][5]["speed_mps"] = None
    new_sanitizer(payload)
    TripSessionPayload.model_validate(payload)


# ------------------------------------------------------------------ upload


async def test_twenty_minute_iphone_trip_is_accepted(committed_client):
    """30 000+ points must return 200 quickly and credit the balance."""
    client = committed_client
    payload = long_trip_payload(client.audit_user_id, minutes=20)

    before = (await client.get(f"/api/v1/users/{client.audit_user_id}/dashboard")).json()

    started = time.perf_counter()
    response = await client.post("/api/v1/telemetry/session", json=payload)
    elapsed_ms = (time.perf_counter() - started) * 1000

    assert response.status_code == 200, response.text[:2000]
    result = response.json()
    assert result["session_id"]
    assert result["duration_seconds"] == pytest.approx(1200, abs=60)
    # A mobile uplink cannot wait for a minute of server CPU.
    assert elapsed_ms < 20000, f"20-minute trip took {elapsed_ms:.0f} ms"

    after = (await client.get(f"/api/v1/users/{client.audit_user_id}/dashboard")).json()
    assert after["total_trips"] == before["total_trips"] + 1
    assert after["total_savings_rub"] > 0


async def test_gzip_upload_is_accepted(committed_client):
    """The phone compresses; the server must decompress transparently."""
    client = committed_client
    payload = long_trip_payload(client.audit_user_id, minutes=6)
    payload["session_id"] = "gzip-" + payload["session_id"]
    body = gzip.compress(json.dumps(payload).encode())

    response = await client.post(
        "/api/v1/telemetry/session",
        content=body,
        headers={"Content-Encoding": "gzip", "Content-Type": "application/json"},
    )
    assert response.status_code == 200, response.text[:2000]
    assert response.json()["session_id"]


async def test_gzip_zip_bomb_is_rejected(committed_client):
    """A compressed body that explodes past the cap must not be parsed."""
    bomb = gzip.compress(b"\x00" * (60 * 1024 * 1024))
    response = await committed_client.post(
        "/api/v1/telemetry/session",
        content=bomb,
        headers={"Content-Encoding": "gzip", "Content-Type": "application/json"},
    )
    assert response.status_code == 413


async def test_malformed_gzip_is_a_client_error(committed_client):
    response = await committed_client.post(
        "/api/v1/telemetry/session",
        content=b"not gzip at all",
        headers={"Content-Encoding": "gzip", "Content-Type": "application/json"},
    )
    assert response.status_code == 400


# ------------------------------------------------------------ compact 422


async def test_invalid_payload_returns_a_compact_422(committed_client):
    """A rejected 4.76 MB body must not be echoed back as megabytes."""
    client = committed_client
    payload = long_trip_payload(client.audit_user_id, minutes=20)
    # Duplicate a timestamp: the validator must reject it.
    payload["telemetry_stream"][100]["t"] = payload["telemetry_stream"][99]["t"]

    response = await client.post("/api/v1/telemetry/session", json=payload)

    assert response.status_code == 422
    assert len(response.content) < 4096, f"422 body is {len(response.content)} bytes"
    detail = response.json()
    assert "input" not in json.dumps(detail), "the request body must never be echoed"
    assert detail["error_count"] >= 1
    assert detail["detail"][0]["loc"] and detail["detail"][0]["msg"]


# ------------------------------------------------------- runtime sample rate


async def test_duplicate_timestamps_after_repair_are_accepted(committed_client):
    """The exact production shape: duplicates repaired on the client, then 200.

    The server also rejects dt < 1 ms and gaps > 2 s at runtime, so the repair
    has to satisfy both, not just strict ordering.
    """
    client = committed_client
    payload = with_duplicate_timestamps(
        long_trip_payload(client.audit_user_id, minutes=20), 20)
    raw = payload["raw_recording"]
    new_sanitizer(payload)

    times = [point["t"] for point in payload["telemetry_stream"]]
    steps = [b - a for a, b in zip(times, times[1:])]
    assert min(steps) >= 0.001, f"smallest step {min(steps)} is under the server minimum"
    assert max(steps) <= 2.0, f"largest step {max(steps)} is over the server gap limit"

    response = await client.post("/api/v1/telemetry/session", json=payload)
    assert response.status_code == 200, response.text[:2000]


async def test_unrepaired_duplicates_are_still_rejected(committed_client):
    """The server must keep rejecting a raw duplicate: the fix is client-side."""
    client = committed_client
    payload = with_duplicate_timestamps(
        long_trip_payload(client.audit_user_id, minutes=6), 20)

    response = await client.post("/api/v1/telemetry/session", json=payload)
    assert response.status_code == 422
    assert len(response.content) < 4096


# ------------------------------------------------------------ cache headers


async def test_html_and_service_worker_are_not_cached(async_client):
    """Safari kept serving the previous deploy's JS to real users."""
    for path in ("/", "/login", "/history", "/setup", "/sw.js"):
        response = await async_client.get(path)
        assert response.status_code == 200, path
        cache = response.headers.get("cache-control", "")
        assert "no-store" in cache, f"{path} returned Cache-Control: {cache!r}"
        assert "must-revalidate" in cache, f"{path} returned Cache-Control: {cache!r}"
