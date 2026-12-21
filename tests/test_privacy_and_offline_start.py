"""The two server tails left open after the Android release.

1. `/privacy` is linked from the Android app (`kPrivacyPolicyUrl`). It used to
   answer 404, which is both a broken link and a 152-ФЗ problem: the notice the
   driver is pointed at has to exist.
2. An offline trip is uploaded hours after it was driven. `Trip.created_at`
   must come from the device's `raw_recording.started_at_ms`, not from the
   server clock, or the trip lands on the wrong day in History and Progress.
   A phone with a broken clock must not be able to file a trip in 1970 or in
   the future, so only plausible values are honoured.
"""
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from app.main import _trip_start_utc
from app.models.db_models import Trip


# --------------------------------------------------------------- /privacy

async def test_privacy_page_is_served(async_client):
    response = await async_client.get("/privacy")

    assert response.status_code == 200
    body = response.text
    assert "Политика обработки персональных данных" in body
    assert "152-ФЗ" in body
    # The Android link must resolve, and the page must be refetched after a
    # deploy rather than served stale from Safari's cache.
    assert "no-store" in response.headers["cache-control"]


async def test_privacy_page_answers_head(async_client):
    response = await async_client.head("/privacy")

    assert response.status_code == 200
    assert "no-store" in response.headers["cache-control"]


def test_android_privacy_link_points_at_privacy_route():
    """Guards the pair: the app's URL and the route must not drift apart."""
    from pathlib import Path

    link = Path(__file__).resolve().parents[1] / "mobile/lib/presentation/widgets/privacy_policy_link.dart"
    source = link.read_text(encoding="utf-8")
    assert "https://autoxak.ru/privacy" in source


# ------------------------------------------------- created_at from device

def _payload(user_id: str, started_at_ms: int, minutes: int = 2, hz: float = 25.0) -> dict:
    duration_s = minutes * 60
    step_ms = int(1000 / hz)
    stream = [
        {
            "t": round((started_at_ms + i * step_ms) / 1000, 3),
            "ax": 0.1, "ay": 0.0, "az": 9.81,
            "gx": 0.0, "gy": 0.0, "gz": 0.0,
            "speed": 12.5, "lat": 55.75, "lon": 37.61,
        }
        for i in range(int(duration_s * hz))
    ]
    gps, motion = [], []
    for i in range(duration_s):
        ts = started_at_ms + i * 1000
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
        "session_id": f"offline-start-{uuid.uuid4().hex[:12]}",
        "user_id": user_id,
        "car_id": "haval_jolion_15t",
        "telemetry_stream": stream,
        "raw_recording": {
            "started_at_ms": started_at_ms,
            "ended_at_ms": started_at_ms + duration_s * 1000,
            "gps": gps, "motion": motion,
            "permissions": {"motion": "granted", "geolocation": "granted"},
            "device": {"app_version": "2.0.0",
                       "user_agent": "Mozilla/5.0 (Linux; Android 15; Pixel)"},
            "end_reason": "user",
        },
    }


async def _stored_trip(client, session_id: str) -> Trip:
    from app.core.database import async_session_factory

    async with async_session_factory() as session:
        trip = (await session.execute(
            select(Trip).where(Trip.client_session_id == session_id)
        )).scalar_one()
        session.expunge(trip)
        return trip


async def test_offline_trip_keeps_device_start_time(committed_client):
    """A trip driven yesterday and synced today belongs to yesterday."""
    user_id = committed_client.audit_user_id
    # 14 hours ago: late-night drive, phone synced the next morning.
    started = datetime.now(timezone.utc) - timedelta(hours=14)
    started_at_ms = int(started.timestamp() * 1000)
    payload = _payload(user_id, started_at_ms)

    response = await committed_client.post("/api/v1/telemetry/session", json=payload)
    assert response.status_code == 200, response.text

    trip = await _stored_trip(committed_client, payload["session_id"])
    stored = trip.created_at
    if stored.tzinfo is None:
        stored = stored.replace(tzinfo=timezone.utc)
    assert abs((stored - started).total_seconds()) < 2, (
        f"created_at {stored} did not follow started_at {started}"
    )


async def test_future_start_time_is_not_trusted(committed_client):
    """A phone clock set forward must not file a trip in the future."""
    user_id = committed_client.audit_user_id
    started_at_ms = int((datetime.now(timezone.utc) + timedelta(days=400)).timestamp() * 1000)
    payload = _payload(user_id, started_at_ms)

    response = await committed_client.post("/api/v1/telemetry/session", json=payload)
    assert response.status_code == 200, response.text

    trip = await _stored_trip(committed_client, payload["session_id"])
    stored = trip.created_at
    if stored.tzinfo is None:
        stored = stored.replace(tzinfo=timezone.utc)
    assert stored <= datetime.now(timezone.utc) + timedelta(minutes=1)


async def test_ancient_start_time_is_not_trusted(committed_client):
    """A phone stuck in the past must not file a trip in 2023."""
    user_id = committed_client.audit_user_id
    started_at_ms = int((datetime.now(timezone.utc) - timedelta(days=365)).timestamp() * 1000)
    payload = _payload(user_id, started_at_ms)

    response = await committed_client.post("/api/v1/telemetry/session", json=payload)
    assert response.status_code == 200, response.text

    trip = await _stored_trip(committed_client, payload["session_id"])
    stored = trip.created_at
    if stored.tzinfo is None:
        stored = stored.replace(tzinfo=timezone.utc)
    assert stored > datetime.now(timezone.utc) - timedelta(days=31)


# --------------------------------------------------- helper unit coverage

@pytest.mark.parametrize("started_at_ms", [0, -1, None])
def test_missing_start_time_falls_back_to_now(started_at_ms):
    assert abs((_trip_start_utc(started_at_ms) - datetime.now(timezone.utc)).total_seconds()) < 5


def test_unrepresentable_timestamp_does_not_raise():
    """The schema allows ms up to year 9999; fromtimestamp must not explode."""
    result = _trip_start_utc(253_402_300_799_999)
    assert abs((result - datetime.now(timezone.utc)).total_seconds()) < 5


def test_plausible_start_time_is_returned_verbatim():
    started = datetime.now(timezone.utc) - timedelta(hours=3)
    result = _trip_start_utc(int(started.timestamp() * 1000))
    assert abs((result - started).total_seconds()) < 1
