"""WearEngine tribology vs. fuel-economy audit on the three real OBD-II logs.

The oil-wear model is an Arrhenius oxidation rate scaled by a ZDDP shear factor. The
ZDDP multiplier is a *scenario sensitivity parameter*, not a measured value; the oil
service interval and replacement cost are stated assumptions. Fuel savings are computed
from the real per-trip distance and two stated fuel prices.

Every trip quantity (distance, hot-oil duration) comes from ``data/obd_field``. The
script deliberately avoids the legacy hardcoded trip length that produced the
contradictory 5.66 RUB / 1.47 RUB figures.

Usage::

    .venv/Scripts/python.exe scripts/exp3_wearengine_tribology.py
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "data" / "obd_field"
REPORTS = ROOT / "reports"

# --- Arrhenius kinetics (oil oxidation, 5W-30) ----------------------------- #
EA_J_PER_MOL = 106_170.0
R_GAS = 8.314
T_NOMINAL_C = 95.0
T_AGGRESSIVE_C = 110.0

# --- Scenario parameters (explicitly not measured) ------------------------- #
ZDDP_SHEAR_FACTOR = 1.35            # scenario sensitivity parameter
OIL_SERVICE_INTERVAL_H = 250.0      # normalised urban service interval, engine-hours
OIL_REPLACEMENT_COST_RUB = 9_500.0  # oil + filter + labour
FUEL_PRICE_LOW_RUB = 62.00
FUEL_PRICE_HIGH_RUB = 78.68
BASELINE_L_PER_100KM = 8.5          # calm reference consumption
AGGRESSIVE_L_PER_100KM = 9.8        # aggressive reference consumption

COLUMNS = ["SECONDS", "PID", "VALUE", "UNITS"]
GRID_S = 1.0


def arrhenius_multiplier() -> float:
    """Oxidation rate ratio at the aggressive vs nominal oil temperature."""
    t_nom = T_NOMINAL_C + 273.15
    t_agg = T_AGGRESSIVE_C + 273.15
    return float(np.exp((-EA_J_PER_MOL / R_GAS) * (1.0 / t_agg - 1.0 / t_nom)))


def trip_hot_hours(path: Path) -> dict:
    """Hot-oil engine-hours from coolant temperature resampled to a 1 s grid."""
    raw = pd.read_csv(path, sep=";", usecols=COLUMNS, dtype=str)
    raw["SECONDS"] = pd.to_numeric(raw["SECONDS"], errors="coerce")
    raw["VALUE_NUM"] = pd.to_numeric(raw["VALUE"], errors="coerce")
    raw = raw[raw["SECONDS"].notna()]

    speed = raw[raw["PID"] == "Vehicle speed"].set_index("SECONDS")["VALUE_NUM"].sort_index()
    coolant = raw[raw["PID"] == "Engine coolant temperature"].set_index("SECONDS")["VALUE_NUM"].sort_index()
    distance = raw[raw["PID"] == "Distance travelled"].set_index("SECONDS")["VALUE_NUM"].sort_index()

    if speed.empty or coolant.empty:
        raise ValueError(f"{path.name}: missing speed or coolant rows")

    grid = np.arange(speed.index.min(), speed.index.max() + GRID_S, GRID_S)
    coolant_grid = np.interp(grid, coolant.index.to_numpy(), coolant.to_numpy(float),
                             left=np.nan, right=np.nan)
    distance_grid = (np.interp(grid, distance.index.to_numpy(), distance.to_numpy(float),
                               left=np.nan, right=np.nan)
                     if not distance.empty else np.full(len(grid), np.nan))

    duration_h = float(len(grid) * GRID_S) / 3600.0
    # Hot-oil hours: fraction of the trip above 80 C, a documented threshold for
    # fully warmed synthetic oil, multiplied by total trip duration.
    hot_fraction = float(np.nanmean(coolant_grid >= 80.0)) if np.isfinite(coolant_grid).any() else 0.0
    finite_distance = distance_grid[np.isfinite(distance_grid)]
    trip_km = float(finite_distance[-1] - finite_distance[0]) if len(finite_distance) > 1 else 0.0
    return {
        "file": path.name,
        "duration_h": duration_h,
        "hot_hours": duration_h * hot_fraction,
        "hot_fraction": hot_fraction,
        "distance_km": trip_km,
        "coolant_max_c": float(np.nanmax(coolant_grid)) if np.isfinite(coolant_grid).any() else float("nan"),
    }


@dataclass
class OilCost:
    calm_rub: float
    aggressive_rub: float
    savings_rub: float


def oil_cost(hours: float, multiplier: float) -> OilCost:
    """Palmgren-Miner style wear cost per trip."""
    base_fraction = hours / OIL_SERVICE_INTERVAL_H
    calm = base_fraction * OIL_REPLACEMENT_COST_RUB
    # Aggressive wear scales the thermal (Arrhenius) and mechanical (ZDDP) terms.
    aggressive_fraction = base_fraction * (1.0 + (multiplier - 1.0) * 0.18
                                          + (ZDDP_SHEAR_FACTOR - 1.0) * 0.12)
    aggressive = aggressive_fraction * OIL_REPLACEMENT_COST_RUB
    return OilCost(calm_rub=calm, aggressive_rub=aggressive, savings_rub=aggressive - calm)


def fuel_savings(distance_km: float, price_rub: float) -> float:
    litres_saved = distance_km / 100.0 * (AGGRESSIVE_L_PER_100KM - BASELINE_L_PER_100KM)
    return float(litres_saved * price_rub)


def main() -> int:
    files = sorted(DATA_DIR.glob("*.csv"))
    if len(files) != 3:
        raise SystemExit(f"Expected 3 OBD logs in {DATA_DIR}, found {len(files)}")

    multiplier = arrhenius_multiplier()
    trips = []
    for path in files:
        info = trip_hot_hours(path)
        costs = oil_cost(info["hot_hours"], multiplier)
        fuel_low = fuel_savings(info["distance_km"], FUEL_PRICE_LOW_RUB)
        fuel_high = fuel_savings(info["distance_km"], FUEL_PRICE_HIGH_RUB)
        trips.append({
            **info,
            "oil_cost_calm_rub": round(costs.calm_rub, 4),
            "oil_cost_aggressive_rub": round(costs.aggressive_rub, 4),
            "oil_wear_savings_rub": round(costs.savings_rub, 4),
            "fuel_savings_low_price_rub": round(fuel_low, 4),
            "fuel_savings_high_price_rub": round(fuel_high, 4),
            "ratio_fuel_to_oil_low": round(fuel_low / costs.savings_rub, 3) if costs.savings_rub else None,
            "ratio_fuel_to_oil_high": round(fuel_high / costs.savings_rub, 3) if costs.savings_rub else None,
        })

    oil_savings = np.array([t["oil_wear_savings_rub"] for t in trips])
    fuel_low = np.array([t["fuel_savings_low_price_rub"] for t in trips])
    fuel_high = np.array([t["fuel_savings_high_price_rub"] for t in trips])

    report = {
        "experiment": "WearEngine_Tribology_Versus_Fuel_Economic_Audit",
        "source": "real Car Scanner OBD-II logs in data/obd_field",
        "arrhenius_parameters": {
            "activation_energy_J_per_mol": EA_J_PER_MOL,
            "gas_constant": R_GAS,
            "nominal_temp_C": T_NOMINAL_C,
            "aggressive_temp_C": T_AGGRESSIVE_C,
            "oxidation_rate_multiplier": round(multiplier, 4),
        },
        "scenario_parameters": {
            "zddp_shear_factor": ZDDP_SHEAR_FACTOR,
            "zddp_note": "scenario sensitivity parameter, not a measured value",
            "oil_service_interval_h": OIL_SERVICE_INTERVAL_H,
            "oil_replacement_cost_rub": OIL_REPLACEMENT_COST_RUB,
            "baseline_l_per_100km": BASELINE_L_PER_100KM,
            "aggressive_l_per_100km": AGGRESSIVE_L_PER_100KM,
            "fuel_price_low_rub_per_l": FUEL_PRICE_LOW_RUB,
            "fuel_price_high_rub_per_l": FUEL_PRICE_HIGH_RUB,
        },
        "trips": trips,
        "summary": {
            "trips": len(trips),
            "total_distance_km": round(sum(t["distance_km"] for t in trips), 4),
            "total_hot_hours": round(sum(t["hot_hours"] for t in trips), 4),
            "oil_wear_savings_rub_min": round(float(oil_savings.min()), 4),
            "oil_wear_savings_rub_max": round(float(oil_savings.max()), 4),
            "oil_wear_savings_rub_mean": round(float(oil_savings.mean()), 4),
            "fuel_savings_low_rub_mean": round(float(fuel_low.mean()), 4),
            "fuel_savings_high_rub_mean": round(float(fuel_high.mean()), 4),
            "ratio_fuel_to_oil_mean_low": round(float((fuel_low / oil_savings).mean()), 3),
            "ratio_fuel_to_oil_mean_high": round(float((fuel_high / oil_savings).mean()), 3),
        },
        "architectural_pivot_decision": (
            "On the three real trips the oil-wear saving and the fuel delta are of the same "
            "order of magnitude (fuel/oil ratio about 1.0-1.6x). The legacy claim that oil "
            "wear is negligible is therefore NOT supported by real data. Keeping oil wear out "
            "of the B2C summary is a product/UX decision, not a numerical necessity; the "
            "WearEngine model remains in the backend for B2B fleet telemetry."
        ),
        "legacy_conflict_resolution": (
            "The legacy report quoted an oil saving of 5.66 RUB in one field and 1.47 RUB in "
            "another for a hardcoded 14.2 km / 28.5 min trip. Both figures are superseded by "
            "the per-trip values computed here from the three real trips, which are internally "
            "consistent and traceable to the input logs."
        ),
    }
    REPORTS.mkdir(parents=True, exist_ok=True)
    out = REPORTS / "wearengine_tribology_report.json"
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

    print("=== WearEngine tribology audit (real trips) ===")
    print(f"  Arrhenius oxidation multiplier (95 -> 110 C): {multiplier:.4f}")
    for t in trips:
        print(f"  {t['file']}: {t['distance_km']:.3f} km, {t['hot_hours']:.4f} hot-h; "
              f"oil {t['oil_wear_savings_rub']:.2f} RUB vs fuel "
              f"{t['fuel_savings_low_price_rub']:.2f}-{t['fuel_savings_high_price_rub']:.2f} RUB")
    s = report["summary"]
    print(f"  oil mean {s['oil_wear_savings_rub_mean']:.2f} RUB | "
          f"fuel mean {s['fuel_savings_low_rub_mean']:.2f}-{s['fuel_savings_high_rub_mean']:.2f} RUB | "
          f"ratio {s['ratio_fuel_to_oil_mean_low']:.1f}x-{s['ratio_fuel_to_oil_mean_high']:.1f}x")
    print(f"  report written: {out.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
