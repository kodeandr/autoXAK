"""Эндпоинты пользовательского эксперимента: события, окно «Про», предзаказ."""

import re
from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies import bearer, require_user
from app.core.database import get_db
from app.core.security import decode_access_token
from app.models.db_models import ProPreorder, User
from app.services.experiment import (
    EVENT_TYPES, TARIFFS, ensure_referral_code, pro_offer_status, record_event, sanitize_ref,
)

router = APIRouter(prefix="/api/v1/experiment", tags=["Эксперимент"])

_CONTACT_RE = re.compile(r"^(@[A-Za-z0-9_]{5,32}|[^@\s]{1,64}@[^@\s]{1,128}\.[^@\s]{2,24})$")


class EventPayload(BaseModel):
    model_config = ConfigDict(extra="forbid")
    event_type: str = Field(max_length=32)
    browser_session_id: Optional[str] = Field(default=None, min_length=1, max_length=64, pattern=r"^[A-Za-z0-9_\-]+$")
    internal_test: bool = False
    initial_ref: Optional[str] = Field(default=None, max_length=128)
    trip_id: Optional[str] = Field(default=None, max_length=64)
    payload: Optional[dict[str, Any]] = None


class PreorderPayload(BaseModel):
    model_config = ConfigDict(extra="forbid")
    tariff: str = Field(max_length=16)
    contact: str = Field(min_length=3, max_length=128)


async def _optional_user(credentials: Optional[HTTPAuthorizationCredentials], db: AsyncSession) -> Optional[User]:
    """page_visit приходит до создания гостя, поэтому токен необязателен; неверный токен игнорируется."""
    if credentials is None or credentials.scheme.lower() != "bearer":
        return None
    claims = decode_access_token(credentials.credentials)
    if not isinstance(claims, dict) or claims.get("purpose", "access") != "access":
        return None
    sub = claims.get("sub")
    user = await db.scalar(select(User).where(User.id == sub).with_for_update()) if isinstance(sub, str) and sub else None
    return None if user is None or user.merged_into else user


@router.post("/event")
async def post_event(payload: EventPayload, db: AsyncSession = Depends(get_db),
                     credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer)):
    if payload.event_type not in EVENT_TYPES:
        raise HTTPException(422, "Неизвестный тип события")
    user = await _optional_user(credentials, db)
    if user is None and payload.event_type != "page_visit":
        raise HTTPException(401, "A valid bearer token is required")
    if len(str(payload.payload or {})) > 2000:
        raise HTTPException(422, "payload слишком большой")
    event = await record_event(db, event_type=payload.event_type, user=user,
                               browser_session_id=payload.browser_session_id,
                               initial_ref=payload.initial_ref, trip_id=payload.trip_id, payload=payload.payload,
                               internal_test=payload.internal_test)
    await db.commit()
    return {"status": "ok", "id": event.id, "channel_type": event.channel_type}


@router.get("/status")
async def experiment_status(user: User = Depends(require_user), db: AsyncSession = Depends(get_db)):
    status = await pro_offer_status(db, user.id)
    code = await ensure_referral_code(db, user)
    await db.commit()
    status["referral_code"] = code
    status["share_url"] = f"https://autoxak.ru/?ref={code}"
    return status


@router.post("/pro-preorder")
async def pro_preorder(payload: PreorderPayload, user: User = Depends(require_user),
                       db: AsyncSession = Depends(get_db)):
    if payload.tariff not in TARIFFS:
        raise HTTPException(422, "Неизвестный тариф")
    contact = payload.contact.strip()
    if not _CONTACT_RE.match(contact):
        raise HTTPException(422, "Укажите Telegram (@username) или email")
    # Serialize duplicate submissions and guest merges on the same owner row.
    user = await db.scalar(select(User).where(User.id == user.id).with_for_update()
                           .execution_options(populate_existing=True))
    if user is None or user.merged_into:
        raise HTTPException(401, "A valid bearer token is required")
    existing = await db.scalar(select(ProPreorder).where(ProPreorder.user_id == user.id))
    if existing:
        return {"status": "ok", "duplicate": True, "id": existing.id}
    order = ProPreorder(user_id=user.id, tariff=payload.tariff, contact=contact,
                        channel_type=user.channel_type, initial_ref=user.initial_ref)
    db.add(order)
    await record_event(db, event_type="pro_preorder_submitted", user=user, browser_session_id=None,
                       initial_ref=None, trip_id=None, payload={"tariff": payload.tariff})
    await db.commit()
    return {"status": "ok", "duplicate": False, "id": order.id}
