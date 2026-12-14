"""Автотесты трекинга эксперимента КТ-3/КТ-4: атрибуция, корректные поездки, окно «Про», выгрузка."""
import secrets
import string
import uuid
from datetime import datetime, timedelta, timezone

import pytest
import pytest_asyncio
from sqlalchemy import delete, select

from app.core.security import create_access_token
from app.models.db_models import ExperimentEvent, ProPreorder, Trip, User
from app.core.database import async_session_factory, engine
from app.services.experiment import (
    EVENT_TYPES,
    TARIFFS,
    apply_ref,
    classify_channel,
    correct_trips,
    ensure_referral_code,
    is_correct_trip,
    pro_offer_status,
    record_event,
    sanitize_ref,
    transfer_attribution,
)


@pytest_asyncio.fixture(autouse=True)
async def _dispose_engine():
    """pytest-asyncio даёт function-scoped loop: пул asyncpg нужно опорожнять в том же loop,
    где соединения открыты, иначе следующая тест-функция получит соединения, привязанные
    к уже закрытому loop. Перед тестом пул сбрасывается без закрытия соединений:
    соединения, оставшиеся от других модулей, живут в чужих (закрытых) loop."""
    await engine.dispose(close=False)
    yield
    await engine.dispose()


# ---------------------------------------------------------------------------
# Additive migrations on pre-existing production tables
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("dialect", ["postgresql", "sqlite"])
async def test_initialize_schema_adds_tracking_columns_before_index(monkeypatch, tmp_path, dialect):
    from sqlalchemy import inspect, text
    from sqlalchemy.ext.asyncio import create_async_engine
    import app.core.database as database

    original = database.engine
    schema = "experiment_migration_" + uuid.uuid4().hex
    if dialect == "postgresql":
        async with original.begin() as connection:
            await connection.execute(text(f"CREATE SCHEMA {schema}"))
        isolated = create_async_engine(database.DATABASE_URL, connect_args={
            "server_settings": {"search_path": schema},
        })
    else:
        pytest.importorskip("aiosqlite")
        isolated = create_async_engine("sqlite+aiosqlite:///" + (tmp_path / "legacy.db").as_posix())
    try:
        async with isolated.begin() as connection:
            await connection.run_sync(database.Base.metadata.create_all)
            await connection.execute(User.__table__.insert().values(id="legacy-user"))
            await connection.execute(text("DROP INDEX ix_users_referral_code"))
            for name in ("initial_ref", "channel_type", "is_internal_test", "referral_code"):
                await connection.execute(text(f"ALTER TABLE users DROP COLUMN {name}"))
        monkeypatch.setattr(database, "engine", isolated)
        await database.initialize_schema()
        await database.initialize_schema()
        async with isolated.connect() as connection:
            columns = await connection.run_sync(lambda sync: {
                c["name"]: c for c in inspect(sync).get_columns("users")
            })
            indexes = await connection.run_sync(lambda sync: inspect(sync).get_indexes("users"))
            for name, length in (("initial_ref", 64), ("channel_type", 32), ("referral_code", 64)):
                assert columns[name]["type"].length == length
            assert columns["channel_type"]["nullable"] is False
            assert columns["is_internal_test"]["nullable"] is False
            assert any(i["name"] == "ix_users_referral_code" and i["unique"] for i in indexes)
            row = (await connection.execute(select(
                User.id, User.initial_ref, User.channel_type, User.is_internal_test, User.referral_code,
            ))).one()
            assert tuple(row) == ("legacy-user", None, "none", False, None)
    finally:
        monkeypatch.setattr(database, "engine", original)
        await isolated.dispose()
        if dialect == "postgresql":
            async with original.begin() as connection:
                await connection.execute(text(f"DROP SCHEMA {schema} CASCADE"))


# ---------------------------------------------------------------------------
# Классификация каналов (c1_* / r_* / cold_* / без метки)
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("ref,expected", [
    ("c1_vk", "circle1"),
    ("c1_pikabu", "circle1"),
    ("r_abc123", "circle2"),
    ("r_XY", "circle2"),
    ("cold_vc", "cold"),
    ("cold_pikabu", "cold"),
    ("cold_club", "cold"),
    ("unknown_label", "none"),
    ("plain", "none"),
    (None, "none"),
    ("", "none"),
    ("   ", "none"),
])
def test_classify_channel_mapping(ref, expected):
    assert classify_channel(ref) == expected


@pytest.mark.parametrize("raw,expected", [
    ("c1_vk", "c1_vk"),
    ("R-2026", "R-2026"),
    ("  r_ab  ", "r_ab"),
    ("a b c", None),
    ("ref;drop users", None),
    ("x" * 65, None),
    ("x" * 64, "x" * 64),
    (None, None),
])
def test_sanitize_ref_rejects_arbitrary_text(raw, expected):
    assert sanitize_ref(raw) == expected


def test_event_types_and_tariffs_are_fixed_sets():
    assert EVENT_TYPES == {"page_visit", "summary_viewed", "pro_offer_shown", "pro_offer_clicked", "pro_preorder_submitted"}
    assert TARIFFS == {"monthly_299", "yearly_2490"}


# ---------------------------------------------------------------------------
# Правило первого касания
# ---------------------------------------------------------------------------


def test_apply_ref_first_touch_never_overwrites():
    user = User(id="ft_1", is_guest=True)
    apply_ref(user, "c1_vc")
    assert user.initial_ref == "c1_vc"
    assert user.channel_type == "circle1"
    # повторная метка не перезаписывает первое касание
    apply_ref(user, "r_other")
    apply_ref(user, "cold_pikabu")
    assert user.initial_ref == "c1_vc"
    assert user.channel_type == "circle1"


def test_apply_ref_invalid_keeps_channel_none():
    user = User(id="ft_2", is_guest=True)
    apply_ref(user, "bad ref with spaces")
    assert user.initial_ref is None
    assert user.channel_type == "none"
    user2 = User(id="ft_3", is_guest=True)
    apply_ref(user2, None)
    assert user2.initial_ref is None
    assert user2.channel_type == "none"


def test_referral_code_prefix_and_first_touch_consistency():
    user = User(id="ft_4", is_guest=True)
    apply_ref(user, "r_ab12cd")
    assert user.channel_type == "circle2"
    user_no = User(id="ft_5", is_guest=True)
    apply_ref(user_no, "weird")
    assert user_no.channel_type == "none"


# ---------------------------------------------------------------------------
# transfer_attribution: перенос полей при _merge_guest
# ---------------------------------------------------------------------------


def test_transfer_attribution_guest_ref_priority():
    guest = User(id="g1", is_guest=True)
    guest.initial_ref = "c1_vc"
    guest.channel_type = "circle1"
    guest.is_internal_test = True
    target = User(id="t1", is_guest=False)
    transfer_attribution(guest, target)
    assert target.initial_ref == "c1_vc"
    assert target.channel_type == "circle1"
    assert target.is_internal_test is True


def test_transfer_attribution_target_keeps_own_ref():
    guest = User(id="g2", is_guest=True)
    guest.initial_ref = "r_ab12cd"
    guest.channel_type = "circle2"
    guest.is_internal_test = True
    target = User(id="t2", is_guest=False)
    target.initial_ref = "cold_pikabu"
    target.channel_type = "cold"
    target.is_internal_test = False
    transfer_attribution(guest, target)
    # метка таргета старше своего первого касания — не трогаем
    assert target.initial_ref == "cold_pikabu"
    assert target.channel_type == "cold"
    # но is_internal_test из гостя переносится
    assert target.is_internal_test is True


def test_transfer_attribution_empty_guest_fills_none_channel():
    guest = User(id="g3", is_guest=True)
    target = User(id="t3", is_guest=False)
    transfer_attribution(guest, target)
    assert target.initial_ref is None
    assert target.channel_type == "none"
    assert target.is_internal_test is False


# ---------------------------------------------------------------------------
# Корректные поездки: duration > 30 с И distance >= 1.0 км
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("duration,distance,expected", [
    (31.0, 1.0, True),        # минимальные границы (строго > 30, не меньше 1.0)
    (30.0, 5.0, False),       # 30 с ровно — не корректная
    (31.0, 0.99, False),      # меньше 1 км
    (600.0, 0.0, False),      # нулевая дистанция
    (600.0, 2.5, True),
    (None, 5.0, False),
    ("abc", 5.0, False),
])
def test_is_correct_trip_boundaries(duration, distance, expected):
    assert is_correct_trip(duration, distance) is expected


async def _mk_trips(user_id, specs):
    """specs: список (created_at, duration_seconds, distance_km). Возвращает id поездок."""
    ids = []
    async with async_session_factory() as session:
        for i, (ts, dur, dist) in enumerate(specs):
            trip = Trip(
                id=f"exp_t_{uuid.uuid4().hex}{i}",
                user_id=user_id,
                car_id="car",
                duration_seconds=dur,
                distance_km=dist,
                created_at=ts,
            )
            session.add(trip)
            ids.append(trip.id)
        await session.commit()
    return ids


async def _cleanup_user(user_id):
    async with async_session_factory() as session:
        await session.execute(delete(Trip).where(Trip.user_id == user_id))
        await session.execute(delete(ExperimentEvent).where(ExperimentEvent.user_id == user_id))
        await session.execute(delete(ProPreorder).where(ProPreorder.user_id == user_id))
        await session.execute(delete(User).where(User.id == user_id))
        await session.commit()


@pytest_asyncio.fixture
async def experiment_user():
    """Чистый пользователь для тестов про-окна; чистится после теста.
    pytest_asyncio.fixture нужен явно: pytest_asyncio.fixture для async-генератора
    корректно входит в тот же function-scoped loop, что и сам тест."""
    user_id = f"exp_user_{uuid.uuid4().hex}"
    async with async_session_factory() as session:
        session.add(User(id=user_id, car_id="car", is_guest=False))
        await session.commit()
    try:
        yield user_id
    finally:
        await _cleanup_user(user_id)


async def test_correct_trips_filters_by_boundary(experiment_user):
    now = datetime.now(timezone.utc)
    await _mk_trips(experiment_user, [
        (now, 30.0, 2.0),        # ровно 30 с — мимо
        (now, 60.0, 0.5),        # короткая дистанция — мимо
        (now, 31.0, 1.0),        # ровно 1 км и >30 с — попадает
        (now, 120.0, 3.4),       # попадает
        (now, 10.0, 10.0),       # слишком короткая — мимо
    ])
    async with async_session_factory() as session:
        rows = await correct_trips(session, experiment_user)
        assert len(rows) == 2
        statuses = await pro_offer_status(session, experiment_user)
        assert statuses["correct_trips"] == 2
        assert statuses["correct_trips_in_window"] == 2
        assert statuses["show_offer"] is False  # ещё не 3


async def test_pro_offer_requires_third_correct_trip_inside_seven_day_window(experiment_user):
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    await _mk_trips(experiment_user, [
        (t0, 600, 5.0),
        (t0 + timedelta(days=2), 600, 5.0),
        (t0 + timedelta(days=6, hours=23), 600, 5.0),   # третья, внутри 7 суток
    ])
    async with async_session_factory() as session:
        status = await pro_offer_status(session, experiment_user)
    assert status["correct_trips"] == 3
    assert status["correct_trips_in_window"] == 3
    assert status["show_offer"] is True
    assert status["show_share"] is True


async def test_pro_offer_not_shown_on_second_trip(experiment_user):
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    await _mk_trips(experiment_user, [
        (t0, 600, 5.0),
        (t0 + timedelta(days=2), 600, 5.0),
    ])
    async with async_session_factory() as session:
        status = await pro_offer_status(session, experiment_user)
    assert status["correct_trips_in_window"] == 2
    assert status["show_offer"] is False


async def test_pro_offer_outside_seven_day_window_does_not_count(experiment_user):
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    await _mk_trips(experiment_user, [
        (t0, 600, 5.0),
        (t0 + timedelta(days=8), 600, 5.0),   # вне окна
        (t0 + timedelta(days=9), 600, 5.0),   # вне окна
    ])
    async with async_session_factory() as session:
        status = await pro_offer_status(session, experiment_user)
    assert status["correct_trips"] == 3
    assert status["correct_trips_in_window"] == 1
    assert status["show_offer"] is False


async def test_pro_offer_suppressed_after_submitted_preorder(experiment_user):
    t0 = datetime(2026, 12, 1, tzinfo=timezone.utc)
    await _mk_trips(experiment_user, [
        (t0, 600, 5.0),
        (t0 + timedelta(days=1), 600, 5.0),
        (t0 + timedelta(days=2), 600, 5.0),
    ])
    async with async_session_factory() as session:
        session.add(ProPreorder(
            user_id=experiment_user, tariff="monthly_299", contact="@exp_user",
            initial_ref="c1_vc", channel_type="circle1",
        ))
        await session.commit()
        status = await pro_offer_status(session, experiment_user)
    assert status["correct_trips_in_window"] == 3
    assert status["already_submitted"] is True
    assert status["show_offer"] is False


# ---------------------------------------------------------------------------
# API: события, предзаказ, статус
# ---------------------------------------------------------------------------


@pytest.mark.parametrize("event_type", sorted(EVENT_TYPES))
async def test_experiment_event_endpoints(committed_client, event_type):
    owner = committed_client.audit_user_id
    res = await committed_client.post(
        "/api/v1/experiment/event",
        json={"event_type": event_type, "browser_session_id": "b_exp_test_1",
              "trip_id": "t_1", "payload": {"note": "ok"}},
        headers={"Authorization": "Bearer " + create_access_token(owner)},
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["status"] == "ok"
    assert body["id"]

    bad = await committed_client.post(
        "/api/v1/experiment/event", json={"event_type": "hack"},
        headers={"Authorization": "Bearer " + create_access_token(owner)},
    )
    assert bad.status_code == 422
    extra = await committed_client.post(
        "/api/v1/experiment/event", json={"event_type": "page_visit", "unknown_field": 1},
        headers={"Authorization": "Bearer " + create_access_token(owner)},
    )
    assert extra.status_code == 422

    anon = await committed_client.post("/api/v1/experiment/event", json={"event_type": "page_visit"},
                                       headers={"Authorization": ""})
    assert anon.status_code == 200
    anon_other = await committed_client.post("/api/v1/experiment/event", json={"event_type": "summary_viewed"},
                                             headers={"Authorization": ""})
    assert anon_other.status_code == 401

    async with async_session_factory() as session:
        saved = await session.execute(select(ExperimentEvent).where(ExperimentEvent.user_id == owner))
        types = {row.event_type for row in saved.scalars().all()}
    assert event_type in types


@pytest.mark.parametrize("tariff,expected", [
    ("monthly_299", "monthly_299"),
    ("yearly_2490", "yearly_2490"),
])
async def test_pro_preorder_persists_and_logs_event(committed_client, tariff, expected):
    owner = committed_client.audit_user_id
    headers = {"Authorization": "Bearer " + create_access_token(owner)}
    res = await committed_client.post(
        "/api/v1/experiment/pro-preorder",
        json={"tariff": tariff, "contact": "@exp_user_1"},
        headers=headers,
    )
    assert res.status_code == 200, res.text
    assert res.json()["duplicate"] is False

    dup = await committed_client.post(
        "/api/v1/experiment/pro-preorder",
        json={"tariff": "yearly_2490", "contact": "@exp_user_1"},
        headers=headers,
    )
    assert dup.status_code == 200
    assert dup.json()["duplicate"] is True

    async with async_session_factory() as session:
        order = await session.scalar(select(ProPreorder).where(ProPreorder.user_id == owner))
        assert order.tariff == expected
        assert order.contact == "@exp_user_1"
        events = await session.execute(
            select(ExperimentEvent).where(
                ExperimentEvent.user_id == owner,
                ExperimentEvent.event_type == "pro_preorder_submitted"))
        assert len(events.scalars().all()) == 1

    bad_tariff = await committed_client.post("/api/v1/experiment/pro-preorder",
                                             json={"tariff": "weekly_99", "contact": "@x_user_1"}, headers=headers)
    assert bad_tariff.status_code == 422
    bad_contact = await committed_client.post("/api/v1/experiment/pro-preorder",
                                              json={"tariff": "monthly_299", "contact": "not-a-contact"}, headers=headers)
    assert bad_contact.status_code == 422


async def test_experiment_status_returns_referral_code_and_share_url(committed_client):
    owner = committed_client.audit_user_id
    res = await committed_client.get("/api/v1/experiment/status")
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["referral_code"].startswith("r_")
    assert body["share_url"] == f"https://autoxak.ru/?ref={body['referral_code']}"
    async with async_session_factory() as session:
        user = await session.get(User, owner)
        assert user.referral_code == body["referral_code"]
    again = (await committed_client.get("/api/v1/experiment/status")).json()
    assert again["referral_code"] == body["referral_code"]


# ---------------------------------------------------------------------------
# Перенос атрибуции при merge гостя
# ---------------------------------------------------------------------------


async def test_guest_merge_transfers_attribution_and_internal_flag(committed_client):
    guest = (await committed_client.post("/api/v1/auth/guest",
                                        json={"ref": "c1_vk", "internal_test": True},
                                        headers={"Authorization": ""})).json()
    guest_id = guest["user_id"]
    # internal_test из /guest выставляется только при ALLOW_INTERNAL_TEST_FLAG=1 —
    # проверяем именно перенос флага, выставляя его явно.
    async with async_session_factory() as session:
        guest_row = await session.get(User, guest_id)
        guest_row.is_internal_test = True
        session.add(Trip(id=str(uuid.uuid4()), user_id=guest_id, car_id="car",
                         duration_seconds=60, distance_km=1.5))
        await session.commit()
    # Маршрут слияния — /login: register создаёт аккаунт, login с guest_id переносит гостя.
    login = "merge" + "".join(secrets.choice(string.ascii_lowercase) for _ in range(6))
    account = (await committed_client.post("/api/v1/auth/register",
                                          json={"login": login, "password": "password123"}))
    assert account.status_code == 200, account.text
    account_id = account.json()["user_id"]
    merged = (await committed_client.post("/api/v1/auth/login",
                                          json={"login": login, "password": "password123",
                                                "guest_id": guest_id},
                                          headers={"Authorization": "Bearer " + guest["token"]}))
    assert merged.status_code == 200, merged.text
    target = merged.json()
    assert target["status"] == "ok"
    target_id = target["user_id"]
    assert target_id == account_id
    async with async_session_factory() as session:
        user = await session.get(User, target_id)
        assert user.initial_ref == "c1_vk"
        assert user.channel_type == "circle1"
        assert user.is_internal_test is True
        trips = await session.execute(select(Trip).where(Trip.user_id == target_id))
        assert len(trips.scalars().all()) == 1
        guest_row = await session.get(User, guest_id)
        assert guest_row.merged_into == target_id
    await _cleanup_user(target_id)
    await _cleanup_user(guest_id)



# ---------------------------------------------------------------------------
# Сквозная цепочка внутреннего аккаунта (is_internal_test = TRUE)
# ---------------------------------------------------------------------------


async def test_internal_account_full_chain_excluded_from_export():
    """page_visit -> 2 существующие поездки + 3-я корректная -> summary_viewed ->
    pro_offer_shown -> pro_preorder_submitted; выгрузка --exclude-internal это не видит."""
    from app.core.database import DATABASE_URL
    from scripts.export_kt4_stats import collect

    user_id = "internal_" + uuid.uuid4().hex
    base = datetime(2026, 11, 1, tzinfo=timezone.utc)
    bsid = "b_internal_" + uuid.uuid4().hex[:10]

    async with async_session_factory() as session:
        session.add(User(id=user_id, car_id="car", is_guest=False,
                         initial_ref="c1_vc", channel_type="circle1",
                         is_internal_test=True))
        await session.flush()
        user = await session.get(User, user_id)
        # page_visit c1-канала (знаменатель Nпер) + 2 существующие НЕкорректные поездки.
        ev = await record_event(session, event_type="page_visit", user=user, browser_session_id=bsid,
                                initial_ref="c1_vc", trip_id=None, payload={"via": "e2e"})
        ev.created_at = base
        session.add_all([
            Trip(id=str(uuid.uuid4()), user_id=user_id, car_id="car",
                 duration_seconds=30, distance_km=1.0, created_at=base),
            Trip(id=str(uuid.uuid4()), user_id=user_id, car_id="car",
                 duration_seconds=20, distance_km=0.4, created_at=base + timedelta(days=1)),
        ])
        await session.commit()
    # 3-я корректная поездка в пределах 7 суток от 1-й; после неё открывается итог.
    async with async_session_factory() as session:
        user = await session.get(User, user_id)
        session.add(Trip(id=str(uuid.uuid4()), user_id=user_id, car_id="car",
                         duration_seconds=600, distance_km=5.0, created_at=base + timedelta(days=2)))
        await session.flush()  # autoflush=False: без flush поездка не попадёт в подсчёт
        status = await pro_offer_status(session, user_id)
        # 30 с ровно и distance=1.0 — НЕ корректная; 20 с — тоже мимо; 600 с/5 км — корректная.
        assert status["correct_trips"] == 1
        assert status["show_offer"] is False  # оффер ждёт 3-ю корректную поездку
        # Дозаряжаем: ещё две корректные в окне, чтобы оффер сработал на 3-й.
        session.add_all([
            Trip(id=str(uuid.uuid4()), user_id=user_id, car_id="car",
                 duration_seconds=600, distance_km=4.0, created_at=base + timedelta(days=3)),
            Trip(id=str(uuid.uuid4()), user_id=user_id, car_id="car",
                 duration_seconds=600, distance_km=3.0, created_at=base + timedelta(days=4)),
        ])
        await session.flush()
        status = await pro_offer_status(session, user_id)
        assert status["correct_trips"] == 3
        assert status["show_offer"] is True
        for etype, ts in (("summary_viewed", base + timedelta(days=5)),
                          ("pro_offer_shown", base + timedelta(days=5))):
            ev = await record_event(session, event_type=etype, user=user, browser_session_id=bsid,
                                    initial_ref=None, trip_id=None, payload=None)
            ev.created_at = ts
        await session.commit()
    # Предзаказ: заявка + событие pro_preorder_submitted; оффер после подачи больше не показывается.
    async with async_session_factory() as session:
        user = await session.get(User, user_id)
        order = ProPreorder(user_id=user_id, tariff="yearly_2490", contact="@internal_e2e",
                            initial_ref="c1_vc", channel_type="circle1")
        order.created_at = base + timedelta(days=6)
        session.add(order)
        ev = await record_event(session, event_type="pro_preorder_submitted", user=user,
                                browser_session_id=None, initial_ref=None, trip_id=None,
                                payload={"tariff": "yearly_2490"})
        ev.created_at = base + timedelta(days=6)
        await session.flush()  # autoflush=False: без flush заявка не видна pro_offer_status
        status = await pro_offer_status(session, user_id)
        await session.commit()
    assert status["already_submitted"] is True
    assert status["show_offer"] is False

    # Обезличенная цепочка: все 5 событий у внутреннего аккаунта.
    async with async_session_factory() as session:
        rows = (await session.execute(
            select(ExperimentEvent).where(ExperimentEvent.user_id == user_id)
            .order_by(ExperimentEvent.created_at))).scalars().all()
        chain = [row.event_type for row in rows]
    assert "page_visit" in chain
    assert "summary_viewed" in chain
    assert "pro_offer_shown" in chain
    assert "pro_preorder_submitted" in chain
    assert len(chain) == 4

    cutoff = base + timedelta(days=14)  # first_summary(base+5d)+7d <= cutoff+1d: окно закрыто
    excluded = await collect(DATABASE_URL, cutoff, True)
    included = await collect(DATABASE_URL, cutoff, False)
    # Дельты изолируют вклад именно этого внутреннего пользователя:
    # чужие не-внутренние строки встречаются в обоих срезах и сокращаются.
    def delta(field):
        return included["circle1"][field] - excluded["circle1"][field]
    # --exclude-internal убил и визит, и заявку внутреннего аккаунта.
    assert delta("npep") >= 1
    assert delta("nride") >= 1
    assert delta("preorder") == 1
    assert delta("yearly") == 1
    # Сам вклад: Nпер 1 визит, окно закрыто, активен, 1 заявка yearly.
    assert included["circle1"]["npep"] - excluded["circle1"]["npep"] >= 1
    assert delta("closed") >= 1
    assert delta("active") >= 1

    await _cleanup_user(user_id)


# ---------------------------------------------------------------------------
# Чистая логика выгрузки export_kt4_stats: pct / build_rows / окно 7 суток
# ---------------------------------------------------------------------------


def test_export_pct_zero_denominator_is_n_r():
    from scripts.export_kt4_stats import pct
    assert pct(0, 0) == "н/р"
    assert pct(5, 0) == "н/р"


def test_export_pct_n_a_not_applicable():
    from scripts.export_kt4_stats import pct
    assert pct(1, 2, na="н/п") == "н/п"
    # Нулевой знаменатель важнее «неприменимо»: считать нечего -> н/р.
    assert pct(0, 0, na="н/п") == "н/р"


def test_export_pct_normal_format_russian_decimal():
    from scripts.export_kt4_stats import pct
    assert pct(1, 4) == "1 / 4 (25,0 %)"
    assert pct(3, 3) == "3 / 3 (100,0 %)"


def test_build_rows_krek_only_for_first_circle():
    from scripts.export_kt4_stats import build_rows, CHANNELS
    data = {}
    for k in ["circle1", "circle2", "cold", "none"]:
        data[k] = {"npep": 10, "nride": 4, "closed": 3, "open": 1,
                   "active": 2, "preorder": 1, "monthly": 1, "yearly": 0, "paying": 0}
    data["none"].update(npep=1, nride=0, closed=0, open=0, active=0, preorder=0, monthly=0, yearly=0, paying=0)
    header, rows = build_rows(data)
    # Заголовки: Показатель + circle1/circle2/cold + Итого + диагностика none.
    assert header[0] == "Показатель"
    assert "Итого" in header
    # Строки счётчиков.
    titles = [row[0] for row in rows]
    assert "Nпер" in titles and "Nезд" in titles and "Nакт" in titles
    # Kрек для 1-го круга считается, для 2-го — н/п.
    krek_rows = [row for row in rows if "Kрек" in row[0]]
    assert len(krek_rows) == 1
    krek = krek_rows[0]
    circle1_val = krek[header.index("1-й круг (circle1)")]
    circle2_val = krek[header.index("2-й круг (circle2)")]
    assert circle2_val == "н/п"          # Kрек определён только для 1-го круга
    # Nпер 2-го круга над Nезд 1-го круга.
    assert circle1_val == "10 / 4 (250,0 %)"
    # (2) Nезд,закр / Nезд: 3 из 4 закрытых.
    r2 = [row for row in rows if row[0] == "(2) Nезд,закр / Nезд"][0]
    assert r2[header.index("1-й круг (circle1)")] == "3 / 4 (75,0 %)"
    # (4) x из n: заявки 1 из 2 активных.
    r4 = [row for row in rows if row[0] == "(4) x из n по «Про» (Nакт)"][0]
    assert r4[header.index("1-й круг (circle1)")] == "1 / 2 (50,0 %)"
    # Диагностическая строка none: Nпер=1, Nезд=0 — знаменатель не нулевой,
    # поэтому (1) показывает честный 0 %, а н/р уходит строкам с Nезд=0 в знаменателе.
    r1 = [row for row in rows if row[0] == "(1) Nезд / Nпер"][0]
    none_col = r1[header.index("Без метки / спорные пересылки")]
    assert none_col == "0 / 1 (0,0 %)"
    r2 = [row for row in rows if row[0] == "(2) Nезд,закр / Nезд"][0]
    assert r2[header.index("Без метки / спорные пересылки")] == "н/р"


async def test_collect_seven_day_window_boundary():
    """Корректная поездка на 8-й день после первой не считает Nакт; ровно 7-й день — считает."""
    import uuid as _uuid
    from app.core.database import DATABASE_URL
    from app.models.db_models import ExperimentEvent, Trip, User
    from sqlalchemy import delete
    from scripts.export_kt4_stats import collect

    base = datetime(2026, 12, 1, tzinfo=timezone.utc)

    async def _run(days_offset_trips, expect_active):
        user_id = "win_" + _uuid.uuid4().hex
        cutoff = base + timedelta(days=14)
        # База до вставки: в тестовой БД могут жить другие circle1-пользователи.
        before = (await collect(DATABASE_URL, cutoff, True))["circle1"].copy()
        async with async_session_factory() as s:
            s.add(User(id=user_id, car_id="car", is_guest=False, channel_type="circle1",
                       initial_ref="c1_win"))
            s.add(ExperimentEvent(user_id=user_id, event_type="summary_viewed", initial_ref="c1_win",
                                  channel_type="circle1", browser_session_id="b_" + _uuid.uuid4().hex[:8],
                                  created_at=base))
            for d in days_offset_trips:
                s.add(Trip(id=str(_uuid.uuid4()), user_id=user_id, car_id="car",
                           duration_seconds=600, distance_km=5.0,
                           created_at=base + timedelta(days=d)))
            await s.commit()
        data = await collect(DATABASE_URL, cutoff, True)
        row = data["circle1"]
        delta = {f: row[f] - before[f] for f in row}
        assert delta["nride"] == 1, "ожидался один Nезд"
        assert delta["closed"] == 1, "окно 7 суток должно быть закрыто к срезу"
        if expect_active:
            assert delta["active"] == 1, delta
        else:
            assert delta["active"] == 0, delta
        async with async_session_factory() as s:
            await s.execute(delete(ExperimentEvent).where(ExperimentEvent.user_id == user_id))
            await s.execute(delete(Trip).where(Trip.user_id == user_id))
            await s.execute(delete(User).where(User.id == user_id))
            await s.commit()

    # Три поездки в пределах 7 суток от первой -> Nакт.
    await _run([0, 2, 6], expect_active=True)
    # Третья поездка на 8-й день — вне окна 7 суток -> не Nакт.
    await _run([0, 2, 8], expect_active=False)
    # Ровно 7 суток (включительно по <= first+7d) -> Nакт.
    await _run([0, 1, 7], expect_active=True)


def test_export_total_includes_unattributed_visits():
    from scripts.export_kt4_stats import build_rows

    fields = ("npep", "nride", "closed", "open", "active", "preorder", "monthly", "yearly", "paying")
    data = {channel: dict.fromkeys(fields, 0) for channel in ("circle1", "circle2", "cold", "none")}
    data["circle1"]["npep"] = 2
    data["none"]["npep"] = 3
    header, rows = build_rows(data)
    visits = next(row for row in rows if row[0] == "Nпер")
    assert visits[header.index("Итого")] == "5"


def test_export_database_url_compose_exec_and_async_driver(monkeypatch):
    from scripts.export_kt4_stats import database_url

    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.setenv("POSTGRES_USER", "autoxak")
    monkeypatch.setenv("POSTGRES_PASSWORD", "test@:/?#password")
    monkeypatch.setenv("POSTGRES_DB", "autoxak_test")
    monkeypatch.delenv("POSTGRES_HOST", raising=False)
    monkeypatch.delenv("POSTGRES_PORT", raising=False)
    url = database_url()
    assert url.drivername == "postgresql+asyncpg"
    assert url.host == "postgres" and url.port == 5432
    assert url.password == "test@:/?#password"
    monkeypatch.setenv("DATABASE_URL", "postgresql://local:pass@localhost:55432/report")
    assert database_url().drivername == "postgresql+asyncpg"
    assert database_url().database == "report"


def test_export_cli_defaults_to_today_utc(monkeypatch, capsys):
    import scripts.export_kt4_stats as exporter

    seen = {}

    async def fake_collect(url, cutoff, exclude_internal):
        seen.update(cutoff=cutoff, exclude_internal=exclude_internal)
        fields = ("npep", "nride", "closed", "open", "active", "preorder", "monthly", "yearly", "paying")
        return {channel: dict.fromkeys(fields, 0) for channel in ("circle1", "circle2", "cold", "none")}

    monkeypatch.setattr(exporter, "collect", fake_collect)
    exporter.main(["--exclude-internal"])
    assert seen["cutoff"].date() == datetime.now(timezone.utc).date()
    assert seen["exclude_internal"] is True
    output = capsys.readouterr().out
    assert "н/р" in output and "н/п" in output
    assert "внутренние аккаунты исключены" in output
    assert "UTC" in output and "Итого" in output


async def test_export_excludes_anonymous_internal_and_duplicate_browser_visits(experiment_user):
    from app.core.database import DATABASE_URL
    from scripts.export_kt4_stats import collect

    cutoff = datetime(2026, 12, 15, tzinfo=timezone.utc)
    created_at = cutoff - timedelta(days=1)
    anonymous_id = "b_marked_" + uuid.uuid4().hex
    linked_id = "b_linked_" + uuid.uuid4().hex
    before_excluded = await collect(DATABASE_URL, cutoff, True)
    before_included = await collect(DATABASE_URL, cutoff, False)
    try:
        async with async_session_factory() as session:
            user = await session.get(User, experiment_user)
            user.is_internal_test = True
            user.initial_ref = "c1_export"
            user.channel_type = "circle1"
            session.add_all([
                ExperimentEvent(event_type="page_visit", browser_session_id=anonymous_id,
                                channel_type="circle1", created_at=created_at,
                                payload_json={"internal_test": True}),
                ExperimentEvent(event_type="page_visit", browser_session_id=linked_id,
                                channel_type="circle1", created_at=created_at),
                ExperimentEvent(event_type="page_visit", browser_session_id=linked_id,
                                channel_type="circle1", created_at=created_at, user_id=user.id),
            ])
            await session.commit()
        excluded = await collect(DATABASE_URL, cutoff, True)
        included = await collect(DATABASE_URL, cutoff, False)
        assert excluded["circle1"]["npep"] == before_excluded["circle1"]["npep"]
        assert included["circle1"]["npep"] - before_included["circle1"]["npep"] == 2
    finally:
        async with async_session_factory() as session:
            await session.execute(delete(ExperimentEvent).where(
                ExperimentEvent.browser_session_id.in_([anonymous_id, linked_id]),
            ))
            await session.commit()


async def test_export_uses_first_visit_channel_not_alphabetical_minimum():
    from app.core.database import DATABASE_URL
    from scripts.export_kt4_stats import collect

    cutoff = datetime(2026, 12, 15, tzinfo=timezone.utc)
    browser_id = "b_first_" + uuid.uuid4().hex
    before = await collect(DATABASE_URL, cutoff, True)
    try:
        async with async_session_factory() as session:
            session.add_all([
                ExperimentEvent(event_type="page_visit", browser_session_id=browser_id,
                                channel_type="cold", created_at=cutoff - timedelta(days=2)),
                ExperimentEvent(event_type="page_visit", browser_session_id=browser_id,
                                channel_type="circle1", created_at=cutoff - timedelta(days=1)),
            ])
            await session.commit()
        after = await collect(DATABASE_URL, cutoff, True)
        assert after["cold"]["npep"] - before["cold"]["npep"] == 1
        assert after["circle1"]["npep"] == before["circle1"]["npep"]
    finally:
        async with async_session_factory() as session:
            await session.execute(delete(ExperimentEvent).where(
                ExperimentEvent.browser_session_id == browser_id,
            ))
            await session.commit()
