"""Regression coverage for browser attribution, anonymous visits and identity merges."""

import asyncio
import uuid

import pytest
from sqlalchemy import delete, or_, select

from app.core.database import async_session_factory
from app.models.db_models import ExperimentEvent, ProPreorder, User


def _credentials():
    return {"login": "Web" + uuid.uuid4().hex[:10].translate(str.maketrans("0123456789", "klmnopqrst")),
            "password": "Abc!12345"}


def _headers(session):
    return {"Authorization": "Bearer " + session["token"]}


async def _cleanup(user_ids, browser_ids):
    async with async_session_factory() as db:
        await db.execute(delete(ExperimentEvent).where(or_(
            ExperimentEvent.user_id.in_(user_ids), ExperimentEvent.browser_session_id.in_(browser_ids))))
        await db.execute(delete(User).where(User.id.in_(user_ids)))
        await db.commit()


@pytest.mark.parametrize("ref,channel", [("c1_launch", "circle1"), ("r_abc123", "circle2"), ("cold_launch", "cold")])
async def test_landing_guest_registration_retains_attribution_and_internal_flag(committed_client, monkeypatch, ref, channel):
    client = committed_client
    monkeypatch.delenv("ALLOW_INTERNAL_TEST_FLAG", raising=False)
    bsid = "b_" + uuid.uuid4().hex
    users = []
    try:
        visit = await client.post("/api/v1/experiment/event", headers={"Authorization": ""}, json={
            "event_type": "page_visit", "browser_session_id": bsid, "initial_ref": ref, "internal_test": True})
        assert visit.status_code == 200, visit.text
        visit_id = visit.json()["id"]
        async with async_session_factory() as db:
            original = await db.get(ExperimentEvent, visit_id)
            original_time = original.created_at
            assert original.user_id is None and original.payload_json["internal_test"] is True

        response = await client.post("/api/v1/auth/guest", headers={"Authorization": ""}, json={
            "ref": ref, "browser_session_id": bsid, "internal_test": True})
        assert response.status_code == 200, response.text
        guest = response.json()
        users.append(guest["user_id"])
        headers = _headers(guest)
        assert (await client.post("/api/v1/experiment/event", headers=headers, json={
            "event_type": "summary_viewed", "browser_session_id": bsid,
            "initial_ref": "cold_override", "internal_test": False})).status_code == 200
        response = await client.post("/api/v1/auth/register", headers=headers,
                                     json=dict(_credentials(), guest_id=guest["user_id"]))
        assert response.status_code == 200, response.text
        account = response.json()
        assert account["user_id"] == guest["user_id"] and account["is_guest"] is False
        status = (await client.get("/api/v1/experiment/status", headers=_headers(account))).json()
        assert status["referral_code"].startswith("r_")
        assert status["share_url"] == "https://autoxak.ru/?ref=" + status["referral_code"]
        assert "internal_test" not in status["share_url"]

        # A landing request may arrive after guest creation or even registration.
        late = await client.post("/api/v1/experiment/event", headers={"Authorization": ""}, json={
            "event_type": "page_visit", "browser_session_id": bsid, "initial_ref": ref})
        assert late.status_code == 200
        async with async_session_factory() as db:
            user = await db.get(User, account["user_id"])
            assert (user.initial_ref, user.channel_type, user.is_internal_test) == (ref, channel, True)
            first = await db.get(ExperimentEvent, visit_id)
            assert first.user_id == user.id and first.created_at == original_time and first.initial_ref == ref
            events = (await db.scalars(select(ExperimentEvent).where(ExperimentEvent.browser_session_id == bsid))).all()
            assert all(event.user_id == user.id and event.channel_type == channel for event in events)
    finally:
        await _cleanup(users, [bsid])


@pytest.mark.parametrize("target_order", [False, True, "guest_first"])
async def test_login_merge_moves_events_and_keeps_one_earliest_preorder(committed_client, target_order):
    client = committed_client
    credentials = _credentials()
    bsid = "b_" + uuid.uuid4().hex
    users = [client.audit_user_id]
    try:
        assert (await client.post("/api/v1/experiment/event", json={
            "event_type": "page_visit", "initial_ref": "cold_existing"})).status_code == 200
        response = await client.post("/api/v1/auth/register", json=dict(credentials, guest_id=client.audit_user_id))
        assert response.status_code == 200, response.text
        if target_order is True:
            first = await client.post("/api/v1/experiment/pro-preorder", json={"tariff": "monthly_299", "contact": "@target_old"})
            assert first.status_code == 200
        guest_response = await client.post("/api/v1/auth/guest", headers={"Authorization": ""}, json={
            "ref": "c1_guest", "browser_session_id": bsid, "internal_test": True})
        assert guest_response.status_code == 200, guest_response.text
        guest = guest_response.json()
        users.append(guest["user_id"])
        headers = _headers(guest)
        assert (await client.post("/api/v1/experiment/event", headers=headers, json={
            "event_type": "summary_viewed", "browser_session_id": bsid})).status_code == 200
        guest_order = await client.post("/api/v1/experiment/pro-preorder", headers=headers,
                                        json={"tariff": "yearly_2490", "contact": "@guest_new"})
        assert guest_order.status_code == 200
        if target_order == "guest_first":
            later = await client.post("/api/v1/experiment/pro-preorder", json={"tariff": "monthly_299", "contact": "@target_old"})
            assert later.status_code == 200
        request = dict(credentials, guest_id=guest["user_id"])
        for _ in range(2):
            merged = await client.post("/api/v1/auth/login", headers=headers, json=request)
            assert merged.status_code == 200, merged.text
            assert merged.json()["user_id"] == client.audit_user_id
        assert (await client.post("/api/v1/experiment/event", headers=headers,
                                  json={"event_type": "summary_viewed"})).status_code == 401
        duplicate = await client.post("/api/v1/experiment/pro-preorder", json={"tariff": "yearly_2490", "contact": "@later_new"})
        assert duplicate.status_code == 200 and duplicate.json()["duplicate"] is True
        async with async_session_factory() as db:
            target = await db.get(User, client.audit_user_id)
            assert target.is_internal_test is True
            assert (target.initial_ref, target.channel_type) == ("cold_existing", "cold")
            orders = (await db.scalars(select(ProPreorder).where(ProPreorder.user_id.in_(users)))).all()
            assert len(orders) == 1 and orders[0].user_id == target.id
            assert orders[0].contact == ("@target_old" if target_order is True else "@guest_new")
            events = (await db.scalars(select(ExperimentEvent).where(ExperimentEvent.user_id.in_(users)))).all()
            assert all(event.user_id == target.id for event in events)
            assert sum(event.event_type == "pro_preorder_submitted" for event in events) == (2 if target_order else 1)
    finally:
        await _cleanup(users, [bsid])


async def test_concurrent_landing_and_guest_requests_leave_no_anonymous_rows(committed_client):
    client = committed_client
    bsid = "b_" + uuid.uuid4().hex
    users = []
    try:
        landing, response = await asyncio.gather(
            client.post("/api/v1/experiment/event", headers={"Authorization": ""}, json={
                "event_type": "page_visit", "browser_session_id": bsid, "initial_ref": "r_racing"}),
            client.post("/api/v1/auth/guest", headers={"Authorization": ""}, json={
                "ref": "r_racing", "browser_session_id": bsid, "internal_test": True}))
        assert response.status_code == landing.status_code == 200
        guest = response.json()
        users.append(guest["user_id"])
        async with async_session_factory() as db:
            events = (await db.scalars(select(ExperimentEvent).where(ExperimentEvent.browser_session_id == bsid))).all()
            assert len(events) == 2
            assert all(event.user_id == guest["user_id"] for event in events)
    finally:
        await _cleanup(users, [bsid])


async def test_concurrent_preorders_are_idempotent_and_event_internal_flag_is_sticky(committed_client):
    client = committed_client
    try:
        for flag in (True, False):
            response = await client.post("/api/v1/experiment/event", json={
                "event_type": "summary_viewed", "internal_test": flag, "initial_ref": "c1_existing"})
            assert response.status_code == 200
        replies = await asyncio.gather(*[client.post("/api/v1/experiment/pro-preorder", json={
            "tariff": "monthly_299", "contact": "@same_owner"}) for _ in range(3)])
        assert all(response.status_code == 200 for response in replies)
        assert sum(not response.json()["duplicate"] for response in replies) == 1
        async with async_session_factory() as db:
            user = await db.get(User, client.audit_user_id)
            assert user.is_internal_test is True and user.initial_ref == "c1_existing"
    finally:
        await _cleanup([client.audit_user_id], [])
