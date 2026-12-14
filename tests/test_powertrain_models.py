"""Unit tests for the four-powertrain scenario models in ``research/powertrain_models``."""
import math

import numpy as np
import pytest

from research import powertrain_models as pm


def _constant_speed_trajectory(speed_mps: float = 20.0, seconds: float = 60.0) -> tuple[np.ndarray, np.ndarray]:
    time = np.arange(0.0, seconds + 1.0, 1.0)
    return time, np.full_like(time, speed_mps)


def _accel_brake_trajectory() -> tuple[np.ndarray, np.ndarray]:
    """Accelerate to 20 m/s, cruise, then brake back to zero."""
    time = np.arange(0.0, 121.0, 1.0)
    speed = np.clip(np.minimum(time * 2.0, (120.0 - time) * 2.0), 0.0, 20.0)
    return time, speed


def _scenario_from_synthetic() -> dict:
    """Build the scenario report from an in-memory trajectory.

    The shipped report is generated from the real OBD log, which is gitignored and
    therefore absent in CI. Tests must not depend on that file, so they replay a
    deterministic synthetic trajectory through the same public code path.
    """
    time_s, speed_mps = _accel_brake_trajectory()
    baseline = pm.simulate(pm.GASOLINE, time_s, speed_mps)
    baseline_l100 = pm.consumption_per_100km(baseline, pm.GASOLINE)
    baseline_source_j = pm.source_energy_j(baseline, pm.GASOLINE)
    rows = []
    for powertrain in pm.POWERTRAINS:
        result = pm.simulate(powertrain, time_s, speed_mps)
        value = pm.consumption_per_100km(result, powertrain)
        unit = "кВт·ч/100 км" if powertrain.kind == "bev" else "л/100 км"
        source_j = pm.source_energy_j(result, powertrain)
        rows.append({
            "key": powertrain.key,
            "kind": powertrain.kind,
            "consumption_per_100km": value,
            "consumption_unit": unit,
            "fuel_l": result["fuel_l"],
            "source_energy_kwh": source_j / pm.J_PER_KWH,
            "source_energy_reduction_vs_gasoline_pct": (1.0 - source_j / baseline_source_j) * 100.0,
            "fuel_savings_vs_gasoline_pct": (1.0 - value / baseline_l100) * 100.0
            if powertrain.kind != "bev" else None,
        })
    return {"powertrains": rows}


# --------------------------------------------------------------------------- #
# Basic contract
# --------------------------------------------------------------------------- #
def test_four_powertrains_present():
    keys = {p.key for p in pm.POWERTRAINS}
    assert keys == {"gasoline_ice", "diesel_ice", "hev", "bev"}


def test_consumption_units_are_labelled_per_powertrain():
    report = _scenario_from_synthetic()
    units = {row["key"]: row["consumption_unit"] for row in report["powertrains"]}
    assert units["gasoline_ice"] == "л/100 км"
    assert units["diesel_ice"] == "л/100 км"
    assert units["hev"] == "л/100 км"
    assert units["bev"] == "кВт·ч/100 км"


# --------------------------------------------------------------------------- #
# Energy conservation and physical sanity
# --------------------------------------------------------------------------- #
def test_wheel_power_zero_at_rest_without_acceleration():
    power = pm.wheel_power(np.zeros(5), np.zeros(5))
    assert np.allclose(power, 0.0)


def test_constant_speed_traction_matches_road_load():
    time, speed = _constant_speed_trajectory(20.0)
    result = pm.simulate(pm.GASOLINE, time, speed)
    # At steady speed only rolling + aero work is required.
    expected_force = pm.MASS_KG * pm.GRAVITY * pm.CRR + 0.5 * pm.RHO_AIR * pm.CDA_M2 * 20.0 ** 2
    expected_j = expected_force * 20.0 * (time[-1] - time[0])
    assert result["traction_energy_j"] == pytest.approx(expected_j, rel=0.02)
    assert result["braking_energy_j"] == pytest.approx(0.0, abs=1e-6)


def test_ice_fuel_energy_conserves_with_efficiency_chain():
    time, speed = _accel_brake_trajectory()
    result = pm.simulate(pm.GASOLINE, time, speed)
    fuel_energy = result["fuel_l"] * pm.GASOLINE_LHV_J_PER_L
    eta = pm.GASOLINE.eta_drivetrain * pm.GASOLINE.eta_thermal
    assert fuel_energy == pytest.approx(result["traction_energy_j"] / eta, rel=1e-9)


def test_hev_uses_less_fuel_than_gasoline_and_recovers_energy():
    time, speed = _accel_brake_trajectory()
    gasoline = pm.simulate(pm.GASOLINE, time, speed)
    hev = pm.simulate(pm.HEV, time, speed)
    assert hev["fuel_l"] < gasoline["fuel_l"]
    assert hev["recovered_energy_j"] > 0.0
    assert hev["engine_wheel_energy_j"] + hev["motor_wheel_energy_j"] == pytest.approx(
        hev["traction_energy_j"], rel=1e-9)


def test_bev_grid_energy_uses_stated_formula():
    time, speed = _accel_brake_trajectory()
    result = pm.simulate(pm.BEV, time, speed)
    # E_grid = 1 / (3.6e6 * eta_chg) * integral P_bat dt  (result is in kWh)
    expected_kwh = result["battery_net_j"] / (pm.J_PER_KWH * pm.BEV.eta_charger)
    assert result["grid_kwh"] == pytest.approx(expected_kwh, rel=1e-12)


def test_bev_regen_never_exceeds_traction():
    time, speed = _accel_brake_trajectory()
    result = pm.simulate(pm.BEV, time, speed)
    assert 0.0 <= result["recovered_energy_j"] <= result["traction_energy_j"]


def test_hev_regen_never_exceeds_traction():
    time, speed = _accel_brake_trajectory()
    result = pm.simulate(pm.HEV, time, speed)
    assert 0.0 <= result["recovered_energy_j"] <= result["traction_energy_j"]


# --------------------------------------------------------------------------- #
# Positive savings / ordering
# --------------------------------------------------------------------------- #
def test_scenario_ordering_is_physical():
    report = _scenario_from_synthetic()
    by_key = {row["key"]: row for row in report["powertrains"]}
    assert by_key["diesel_ice"]["fuel_l"] < by_key["gasoline_ice"]["fuel_l"]
    assert by_key["hev"]["fuel_l"] < by_key["diesel_ice"]["fuel_l"]
    for key in ("diesel_ice", "hev", "bev"):
        assert by_key[key]["source_energy_reduction_vs_gasoline_pct"] > 0.0


def test_gasoline_is_the_energy_baseline():
    report = _scenario_from_synthetic()
    by_key = {row["key"]: row for row in report["powertrains"]}
    assert by_key["gasoline_ice"]["source_energy_reduction_vs_gasoline_pct"] == pytest.approx(0.0)


# --------------------------------------------------------------------------- #
# Unit conversions
# --------------------------------------------------------------------------- #
def test_consumption_scales_with_distance():
    time, speed = _constant_speed_trajectory(20.0, 60.0)
    short = pm.simulate(pm.GASOLINE, time, speed)
    long_time = np.arange(0.0, 121.0, 1.0)
    long_speed = np.full_like(long_time, 20.0)
    longer = pm.simulate(pm.GASOLINE, long_time, long_speed)
    assert pm.consumption_per_100km(short, pm.GASOLINE) == pytest.approx(
        pm.consumption_per_100km(longer, pm.GASOLINE), rel=1e-9)


def test_consumption_per_100km_requires_positive_distance():
    empty = {"distance_m": 0.0, "fuel_l": 0.0, "grid_kwh": 0.0}
    with pytest.raises(ValueError):
        pm.consumption_per_100km(empty, pm.GASOLINE)


# --------------------------------------------------------------------------- #
# Edge cases
# --------------------------------------------------------------------------- #
def test_empty_trajectory_rejected():
    with pytest.raises(ValueError):
        pm.simulate(pm.GASOLINE, np.array([]), np.array([]))


def test_non_monotonic_time_rejected():
    with pytest.raises(ValueError):
        pm.simulate(pm.GASOLINE, np.array([0.0, 2.0, 1.0]), np.array([0.0, 1.0, 2.0]))


def test_negative_speed_rejected():
    with pytest.raises(ValueError):
        pm.simulate(pm.GASOLINE, np.array([0.0, 1.0]), np.array([0.0, -1.0]))


def test_non_finite_speed_rejected():
    with pytest.raises(ValueError):
        pm.simulate(pm.GASOLINE, np.array([0.0, 1.0]), np.array([0.0, math.nan]))


def test_single_sample_trajectory_is_zero_energy():
    result = pm.simulate(pm.BEV, np.array([0.0]), np.array([10.0]))
    assert result["traction_energy_j"] == 0.0
    assert result["grid_kwh"] == 0.0


def test_mismatched_shapes_rejected():
    with pytest.raises(ValueError):
        pm.simulate(pm.GASOLINE, np.array([0.0, 1.0]), np.array([0.0]))
