"""Трекинг эксперимента КТ-3/КТ-4: атрибуция первого касания, корректные поездки, окно «Про»."""

import re
import secrets
import string
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models.db_models import ExperimentEvent, ProPreorder, Trip, User

MIN_TRIP_SECONDS = 30.0   # строго больше
MIN_TRIP_KM = 1.0         # не меньше
PRO_REQUIRED_TRIPS = 3
PRO_WINDOW = timedelta(days=7)
EVENT_TYPES = {"page_visit", "summary_viewed", "pro_offer_shown", "pro_offer_clicked", "pro_preorder_submitted"}
TARIFFS = {"monthly_299", "yearly_2490"}
_REF_RE = re.compile(r"^[A-Za-z0-9_\-]{1,64}$")
_ALPHABET = string.ascii_lowercase + string.digits


def sanitize_ref(raw: Optional[str]) -> Optional[str]:
    """Возвращает безопасную метку ref либо None; произвольный текст не сохраняется."""
    if not raw:
        return None
    raw = raw.strip()
    return raw if _REF_RE.match(raw) else None


def classify_channel(ref: Optional[str]) -> str:
    ref = sanitize_ref(ref)
    if not ref:
        return "none"
    if ref.startswith("c1_"):
        return "circle1"
    if ref.startswith("r_"):
        return "circle2"
    if ref.startswith("cold_"):
        return "cold"
    return "none"


def new_referral_code() -> str:
    return "r_" + "".join(secrets.choice(_ALPHABET) for _ in range(6))


async def ensure_referral_code(db: AsyncSession, user: User) -> str:
    if user.referral_code:
        return user.referral_code
    for _ in range(20):
        code = new_referral_code()
        taken = await db.scalar(select(func.count()).select_from(User).where(User.referral_code == code))
        if not taken:
            user.referral_code = code
            return code
    raise RuntimeError("Не удалось сгенерировать уникальный referral_code")


def apply_ref(user: User, ref: Optional[str]) -> None:
    """First-touch: метка записывается только если у пользователя её ещё нет."""
    ref = sanitize_ref(ref)
    if ref and not user.initial_ref:
        user.initial_ref = ref
        user.channel_type = classify_channel(ref)
    elif not user.channel_type:
        user.channel_type = "none"


def transfer_attribution(guest: User, target: User) -> None:
    """Перенос атрибуции при слиянии гостя; метка гостя старше, поэтому имеет приоритет."""
    if guest.initial_ref and not target.initial_ref:
        target.initial_ref = guest.initial_ref
        target.channel_type = guest.channel_type or classify_channel(guest.initial_ref)
    elif not target.channel_type:
        target.channel_type = guest.channel_type or "none"
    # Флаг всегда нормализуется до bool: один раз TRUE — остаётся TRUE.
    target.is_internal_test = bool(target.is_internal_test or guest.is_internal_test)


def is_correct_trip(duration_seconds, distance_km) -> bool:
    try:
        return float(duration_seconds) > MIN_TRIP_SECONDS and float(distance_km) >= MIN_TRIP_KM
    except (TypeError, ValueError):
        return False


async def correct_trips(db: AsyncSession, user_id: str):
    rows = await db.execute(
        select(Trip.id, Trip.created_at).where(
            Trip.user_id == user_id,
            Trip.duration_seconds > MIN_TRIP_SECONDS,
            Trip.distance_km >= MIN_TRIP_KM,
        ).order_by(Trip.created_at)
    )
    return rows.all()


def _aware(value: datetime) -> datetime:
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


async def pro_offer_status(db: AsyncSession, user_id: str) -> dict:
    trips = await correct_trips(db, user_id)
    count = len(trips)
    submitted = await db.scalar(select(func.count()).select_from(ProPreorder).where(ProPreorder.user_id == user_id)) or 0
    within = 0
    if trips:
        first = _aware(trips[0].created_at)
        within = sum(1 for t in trips if _aware(t.created_at) <= first + PRO_WINDOW)
    return {
        "correct_trips": count,
        "correct_trips_in_window": within,
        "already_submitted": bool(submitted),
        "show_offer": within >= PRO_REQUIRED_TRIPS and not submitted,
        "show_share": count >= 1,
    }


async def record_event(db: AsyncSession, *, event_type: str, user: Optional[User], browser_session_id: Optional[str],
                       initial_ref: Optional[str], trip_id: Optional[str], payload: Optional[dict]) -> ExperimentEvent:
    ref = user.initial_ref if user and user.initial_ref else sanitize_ref(initial_ref)
    channel = user.channel_type if user and user.channel_type else classify_channel(ref)
    event = ExperimentEvent(
        user_id=user.id if user else None, browser_session_id=browser_session_id, event_type=event_type,
        initial_ref=ref, channel_type=channel, trip_id=trip_id, payload_json=payload,
    )
    db.add(event)
    return event
