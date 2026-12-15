"""Regression checks for the pre-demo UX polish (favicon, garage fuel price)."""
import re
from pathlib import Path

import pytest
from httpx import AsyncClient

STATIC_DIR = Path(__file__).resolve().parent.parent / "static"


async def test_favicon_is_served(async_client: AsyncClient):
    """GET /favicon.ico must answer 200 with an image body, never 404."""
    response = await async_client.get("/favicon.ico")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("image/")
    assert response.content
    assert "max-age" in response.headers.get("cache-control", "")


async def test_favicon_head_and_svg_asset(async_client: AsyncClient):
    head = await async_client.head("/favicon.ico")
    assert head.status_code == 200
    svg = await async_client.get("/static/favicon.svg")
    assert svg.status_code == 200
    assert "<svg" in svg.text


@pytest.mark.parametrize("page", ["index.html", "login.html", "setup.html", "history.html"])
def test_pages_link_the_favicon(page: str):
    markup = (STATIC_DIR / page).read_text(encoding="utf-8")
    assert re.search(r'<link rel="icon"[^>]*favicon\.svg', markup), page
    assert re.search(r'<link rel="icon"[^>]*favicon\.ico', markup), page


async def test_profile_accepts_and_returns_fuel_price(async_client: AsyncClient):
    """The garage fuel-price field persists through the existing profile endpoint."""
    user_id = "test_user_coverage"
    saved = await async_client.post(
        f"/api/v1/users/{user_id}/profile", json={"fuel_price_rub": 78.15}
    )
    assert saved.status_code == 200
    assert saved.json()["fuel_price_rub"] == 78.15
    profile = await async_client.get(f"/api/v1/users/{user_id}/profile")
    assert profile.json()["fuel_price_rub"] == 78.15


async def test_profile_rejects_out_of_range_fuel_price(async_client: AsyncClient):
    response = await async_client.post(
        "/api/v1/users/test_user_coverage/profile", json={"fuel_price_rub": 0}
    )
    assert response.status_code == 422


def test_garage_keeps_fuel_price_optional():
    """An untouched price input must not overwrite the stored value."""
    markup = (STATIC_DIR / "setup.html").read_text(encoding="utf-8")
    assert 'id="registry-fuel-price"' in markup
    assert 'id="manual-fuel-price"' in markup
    assert "if (Number.isFinite(vehicleData.fuel_price_rub)) profilePayload.fuel_price_rub" in markup
