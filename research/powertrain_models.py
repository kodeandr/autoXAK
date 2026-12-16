"""Physically transparent quasi-static scenario models for four powertrain types.

This module replays a *recorded speed trajectory* through four drivetrain energy
balances: gasoline ICE, diesel ICE, hybrid electric (HEV) and battery electric (BEV).
It is a scenario comparison on one recorded trajectory, **not** an external validation
of diesel, HEV or BEV vehicles.

Energy balance (level road, backward quasi-static model)
--------------------------------------------------------
At the wheels the required mechanical power is::

    F(t) = m a(t) + m g C_rr + 0.5 rho C_d A v(t)^2
    P_wheel(t) = F(t) v(t)

Positive power is tractive demand; negative power is braking that must be dissipated or
recovered. For each powertrain the source energy is::

    ICE  : E_fuel = E_wheel_pos / (eta_dt * eta_thermal)
    HEV  : E_wheel_engine = E_wheel_pos - E_wheel_motor
           E_wheel_motor  = eta_em^2 * eta_batt_rt * min(E_brake, cap)
           E_fuel         = E_wheel_engine / (eta_dt * eta_thermal)
    BEV  : E_batt_net = E_wheel_pos / eta_em - eta_em * min(E_brake, cap)
           E_grid     = (1 / (3.6e6 * eta_chg)) * integral P_bat(t) dt

The grid-charging formula is exactly ``E_grid = 1/(3.6e6 * eta_chg) * ∫ P_bat(t) dt``,
where ``∫ P_bat dt`` is the net battery energy in joules and ``3.6e6`` converts J to kWh.

All numerical parameters below are stated assumptions for the scenario, not measured
properties of any specific vehicle.
"""
from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
TRAJECTORY = ROOT / "data" / "obd_field" / "2026-10-30 07-10-44.csv"
REPORTS = ROOT / "reports"

GRAVITY = 9.80665
RHO_AIR = 1.225
J_PER_KWH = 3.6e6

# Scenario vehicle (a compact C-segment crossover; values are assumptions).
MASS_KG = 1500.0
CRR = 0.012
CDA_M2 = 0.65

# Fuel properties. LHV is lower heating value; density is a nominal reference value.
GASOLINE_LHV_J_PER_L = 32.2e6
DENSITY_GASOLINE_KG_M3 = 745.0
DIESEL_LHV_J_PER_L = 35.8e6
DENSITY_DIESEL_KG_M3 = 835.0


@dataclass(frozen=True)
class Powertrain:
    """Static efficiency chain of one powertrain."""

    key: str
    label_ru: str
    kind: str                 # "ice" | "hev" | "bev"
    eta_thermal: float        # engine brake thermal efficiency (traction)
    eta_drivetrain: float     # gearbox + final drive
    eta_motor: float          # motor/generator efficiency (HEV, BEV)
    eta_battery_roundtrip: float
    regen_cap_fraction: float  # share of braking energy the pack may accept
    eta_charger: float        # grid -> battery (BEV only)
    lhv_j_per_l: float        # 0 for BEV
    density_kg_m3: float      # 0 for BEV


GASOLINE = Powertrain(
    key="gasoline_ice", label_ru="Бензиновый ДВС", kind="ice",
    eta_thermal=0.30, eta_drivetrain=0.91, eta_motor=0.0,
    eta_battery_roundtrip=0.0, regen_cap_fraction=0.0, eta_charger=0.0,
    lhv_j_per_l=GASOLINE_LHV_J_PER_L, density_kg_m3=DENSITY_GASOLINE_KG_M3)

DIESEL = Powertrain(
    key="diesel_ice", label_ru="Дизельный ДВС", kind="ice",
    eta_thermal=0.38, eta_drivetrain=0.92, eta_motor=0.0,
    eta_battery_roundtrip=0.0, regen_cap_fraction=0.0, eta_charger=0.0,
    lhv_j_per_l=DIESEL_LHV_J_PER_L, density_kg_m3=DENSITY_DIESEL_KG_M3)

HEV = Powertrain(
    key="hev", label_ru="Гибрид (HEV)", kind="hev",
    eta_thermal=0.38, eta_drivetrain=0.91, eta_motor=0.92,
    eta_battery_roundtrip=0.90, regen_cap_fraction=0.75, eta_charger=0.0,
    lhv_j_per_l=GASOLINE_LHV_J_PER_L, density_kg_m3=DENSITY_GASOLINE_KG_M3)

BEV = Powertrain(
    key="bev", label_ru="Электромобиль (BEV)", kind="bev",
    eta_thermal=0.0, eta_drivetrain=1.0, eta_motor=0.92,
    eta_battery_roundtrip=0.95, regen_cap_fraction=0.70, eta_charger=0.92,
    lhv_j_per_l=0.0, density_kg_m3=0.0)

POWERTRAINS = (GASOLINE, DIESEL, HEV, BEV)


def wheel_power(speed_mps: np.ndarray, accel_mps2: np.ndarray,
                mass_kg: float = MASS_KG, crr: float = CRR,
                cda_m2: float = CDA_M2) -> np.ndarray:
    """Signed mechanical power at the wheels, W (positive = traction)."""
    speed = np.asarray(speed_mps, dtype=float)
    accel = np.asarray(accel_mps2, dtype=float)
    if speed.shape != accel.shape:
        raise ValueError("speed and acceleration must have the same shape")
    force = mass_kg * accel + mass_kg * GRAVITY * crr + 0.5 * RHO_AIR * cda_m2 * speed ** 2
    return force * speed


def simulate(powertrain: Powertrain, time_s: np.ndarray, speed_mps: np.ndarray,
             mass_kg: float = MASS_KG, crr: float = CRR, cda_m2: float = CDA_M2) -> dict:
    """Replay one trajectory through one powertrain and return an energy balance."""
    time = np.asarray(time_s, dtype=float)
    speed = np.asarray(speed_mps, dtype=float)
    if time.shape != speed.shape:
        raise ValueError("time and speed must have the same shape")
    if len(time) == 0:
        raise ValueError("trajectory must contain at least one sample")
    if len(time) > 1 and np.any(np.diff(time) <= 0):
        raise ValueError("time must be strictly increasing")
    if np.any(~np.isfinite(speed)) or np.any(speed < 0):
        raise ValueError("speed must be finite and non-negative")

    accel = np.gradient(speed, time) if len(time) > 1 else np.zeros_like(speed)
    power = wheel_power(speed, accel, mass_kg=mass_kg, crr=crr, cda_m2=cda_m2)

    if len(time) > 1:
        dt = np.diff(time)
        traction_j = float(np.sum(np.maximum(power[:-1], 0.0) * dt))
        braking_j = float(np.sum(np.maximum(-power[:-1], 0.0) * dt))
        distance_m = float(np.sum(0.5 * (speed[:-1] + speed[1:]) * dt))
    else:
        traction_j = braking_j = distance_m = 0.0

    recovered_j = 0.0
    grid_kwh = 0.0
    fuel_l = 0.0
    battery_net_j = 0.0
    engine_wheel_j = traction_j
    motor_wheel_j = 0.0

    if powertrain.kind == "ice":
        fuel_j = traction_j / (powertrain.eta_drivetrain * powertrain.eta_thermal)
        fuel_l = fuel_j / powertrain.lhv_j_per_l
    elif powertrain.kind == "hev":
        # Regenerative braking: wheels -> motor/generator -> pack -> motor -> wheels.
        accepted_j = braking_j * powertrain.regen_cap_fraction
        recovered_j = powertrain.eta_motor ** 2 * powertrain.eta_battery_roundtrip * accepted_j
        recovered_j = min(recovered_j, traction_j)
        motor_wheel_j = recovered_j
        engine_wheel_j = traction_j - motor_wheel_j
        fuel_j = engine_wheel_j / (powertrain.eta_drivetrain * powertrain.eta_thermal)
        fuel_l = fuel_j / powertrain.lhv_j_per_l
        battery_net_j = 0.0
    elif powertrain.kind == "bev":
        traction_batt_j = traction_j / powertrain.eta_motor
        accepted_j = braking_j * powertrain.regen_cap_fraction
        regen_batt_j = powertrain.eta_motor * accepted_j
        battery_net_j = max(0.0, traction_batt_j - regen_batt_j)
        recovered_j = min(regen_batt_j * powertrain.eta_motor, traction_j)
        grid_kwh = battery_net_j / (J_PER_KWH * powertrain.eta_charger)
    else:  # pragma: no cover - guarded by construction
        raise ValueError(f"Unknown powertrain kind: {powertrain.kind}")

    return {
        "powertrain": powertrain.key,
        "traction_energy_j": traction_j,
        "braking_energy_j": braking_j,
        "recovered_energy_j": recovered_j,
        "engine_wheel_energy_j": engine_wheel_j,
        "motor_wheel_energy_j": motor_wheel_j,
        "battery_net_j": battery_net_j,
        "grid_kwh": grid_kwh,
        "fuel_l": fuel_l,
        "distance_m": distance_m,
    }


def source_energy_j(result: dict, powertrain: Powertrain) -> float:
    """Energy drawn from the fuel tank or the grid, in joules."""
    if powertrain.kind == "bev":
        return result["grid_kwh"] * J_PER_KWH
    return result["fuel_l"] * powertrain.lhv_j_per_l


def consumption_per_100km(result: dict, powertrain: Powertrain) -> float:
    """L/100 km for ICE/HEV, kWh/100 km for BEV."""
    distance_km = result["distance_m"] / 1000.0
    if distance_km <= 0:
        raise ValueError("distance must be positive to compute per-100 km consumption")
    if powertrain.kind == "bev":
        return result["grid_kwh"] / distance_km * 100.0
    return result["fuel_l"] / distance_km * 100.0


def load_trajectory(path: Path) -> tuple[np.ndarray, np.ndarray]:
    """Read a Car Scanner log and return (seconds, speed_m/s) on a 1 s grid."""
    import pandas as pd

    raw = pd.read_csv(path, sep=";", usecols=["SECONDS", "PID", "VALUE"], dtype=str)
    raw["SECONDS"] = pd.to_numeric(raw["SECONDS"], errors="coerce")
    raw["VALUE_NUM"] = pd.to_numeric(raw["VALUE"], errors="coerce")
    speed = raw[(raw["PID"] == "Vehicle speed") & raw["SECONDS"].notna()]
    speed = speed.set_index("SECONDS")["VALUE_NUM"].sort_index()
    if speed.empty:
        raise ValueError(f"{path}: no Vehicle speed rows")
    grid = np.arange(speed.index.min(), speed.index.max() + 1.0, 1.0)
    values = np.interp(grid, speed.index.to_numpy(), speed.to_numpy(float))
    return grid - grid[0], values / 3.6


def scenario_report(trajectory_path: Path = TRAJECTORY) -> dict:
    time_s, speed_mps = load_trajectory(trajectory_path)
    distance_km = float(np.sum(0.5 * (speed_mps[:-1] + speed_mps[1:]) * np.diff(time_s)) / 1000.0)
    baseline = simulate(GASOLINE, time_s, speed_mps)
    baseline_l100 = consumption_per_100km(baseline, GASOLINE)

    baseline_source_j = source_energy_j(baseline, GASOLINE)
    rows = []
    for powertrain in POWERTRAINS:
        result = simulate(powertrain, time_s, speed_mps)
        value = consumption_per_100km(result, powertrain)
        unit = "кВт·ч/100 км" if powertrain.kind == "bev" else "л/100 км"
        # Primary source energy (tank or grid) is the only quantity comparable across units.
        source_j = source_energy_j(result, powertrain)
        energy_savings_pct = (1.0 - source_j / baseline_source_j) * 100.0
        rows.append({
            **asdict(powertrain),
            "traction_energy_kwh": result["traction_energy_j"] / J_PER_KWH,
            "braking_energy_kwh": result["braking_energy_j"] / J_PER_KWH,
            "recovered_energy_kwh": result["recovered_energy_j"] / J_PER_KWH,
            "engine_wheel_energy_j": result["engine_wheel_energy_j"],
            "fuel_l": result["fuel_l"],
            "grid_kwh": result["grid_kwh"],
            "source_energy_kwh": source_j / J_PER_KWH,
            "consumption_per_100km": value,
            "consumption_unit": unit,
            "source_energy_reduction_vs_gasoline_pct": energy_savings_pct,
            "fuel_savings_vs_gasoline_pct": (1.0 - value / baseline_l100) * 100.0
            if powertrain.kind != "bev" else None,
        })

    return {
        "experiment": "Four_Powertrain_Scenario_Comparison",
        "trajectory": {
            "file": trajectory_path.name,
            "distance_km": round(distance_km, 4),
            "duration_min": round(float(time_s[-1] - time_s[0]) / 60.0, 4),
            "grid_points": int(len(time_s)),
        },
        "scope_statement": (
            "Scenario comparison on one recorded gasoline-car trajectory. It is NOT an "
            "external validation of diesel, HEV or BEV vehicles, and does not account for "
            "engine maps, hybrid energy management, thermal effects or road grade."
        ),
        "vehicle_assumptions": {"mass_kg": MASS_KG, "crr": CRR, "cda_m2": CDA_M2},
        "powertrains": rows,
    }


def make_figure(path: Path, report: dict) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    rows = report["powertrains"]
    labels = [row["label_ru"] for row in rows]
    colors = ["#dc2626", "#0f766e", "#2563eb", "#7c3aed"]
    values = [row["consumption_per_100km"] for row in rows]

    fig, axes = plt.subplots(1, 2, figsize=(14, 5.6), layout="constrained")
    ax = axes[0]
    bars = ax.bar(labels, values, color=colors)
    for bar, row in zip(bars, rows):
        ax.text(bar.get_x() + bar.get_width() / 2, bar.get_height(),
                f"{row['consumption_per_100km']:.2f}\n{row['consumption_unit']}",
                ha="center", va="bottom", fontsize=9)
    ax.set_ylabel("Расход энергии на 100 км")
    ax.set_title("Расход по типам силовой установки\n(сценарий на записанной траектории)")
    ax.tick_params(axis="x", rotation=12)
    ax.grid(axis="y", alpha=0.3)

    ax = axes[1]
    traction = rows[0]["traction_energy_kwh"]
    source = [row["source_energy_kwh"] for row in rows]
    ax.bar(labels, source, color=colors, alpha=0.85, label="Энергия из источника, кВт·ч")
    ax.axhline(traction, color="#0f172a", linestyle="--", linewidth=1.2,
               label=f"Тяговая энергия на колёсах: {traction:.2f} кВт·ч")
    for bar, row in zip(ax.patches, rows):
        ax.text(bar.get_x() + bar.get_width() / 2, bar.get_height(),
                f"рекуп. {row['recovered_energy_kwh']:.2f}", ha="center", va="bottom", fontsize=8)
    ax.set_ylabel("Энергия, кВт·ч")
    ax.set_title("Энергетический баланс и рекуперация")
    ax.tick_params(axis="x", rotation=12)
    ax.legend(fontsize=8, loc="upper right")
    ax.grid(axis="y", alpha=0.3)

    fig.suptitle(f"Сценарное сравнение 4 типов силовой установки на траектории "
                 f"{report['trajectory']['distance_km']:.2f} км", fontsize=13, fontweight="bold")
    fig.savefig(path, dpi=300)
    plt.close(fig)


def main() -> int:
    REPORTS.mkdir(parents=True, exist_ok=True)
    report = scenario_report()
    out = REPORTS / "powertrain_extension_report.json"
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    make_figure(REPORTS / "powertrain_comparison.png", report)

    print(f"=== Powertrain scenario on {report['trajectory']['distance_km']:.3f} km trajectory ===")
    for row in report["powertrains"]:
        fuel = (f", fuel -{row['fuel_savings_vs_gasoline_pct']:.1f}%"
                if row["fuel_savings_vs_gasoline_pct"] is not None else "")
        print(f"  {row['key']:14s}: {row['consumption_per_100km']:7.2f} {row['consumption_unit']}"
              f"{fuel}, primary energy -{row['source_energy_reduction_vs_gasoline_pct']:.1f}%")
    print(f"  report written: {out.name}, powertrain_comparison.png")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
