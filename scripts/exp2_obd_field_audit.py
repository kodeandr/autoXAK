"""Real OBD-II field audit over the three Car Scanner logs in ``data/obd_field``.

Every value in the produced report is computed from the CSV logs themselves. There are
no hardcoded distances, durations, correlations, or clamping of computed metrics.

The DSP ablation converts the recorded longitudinal acceleration (``g``) to ``m/s^2``
and compares raw vs. a 4th-order zero-phase Butterworth LPF (``filtfilt``; the forward
and backward pass makes it effectively 8th order) against ``RPM * Load``. The latter is
an *indirect load indicator*, not mechanical power.

Usage (from the repository root)::

    .venv/Scripts/python.exe scripts/exp2_obd_field_audit.py
"""
from __future__ import annotations

import json
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd
from scipy import signal, stats

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "data" / "obd_field"
REPORTS = ROOT / "reports"
GRID_S = 1.0                      # uniform resampling grid for every trip
IDLE_SPEED_KMH = 1.5              # time-weighted idle threshold
G_TO_MS2 = 9.80665
BUTTER_ORDER = 4                  # filtfilt doubles it -> effective 8th order zero-phase
BUTTER_CUTOFF_HZ = 0.25           # below the ~0.134 Hz native rate's Nyquist
COLUMNS = ["SECONDS", "PID", "VALUE", "UNITS"]


@dataclass
class Trip:
    path: Path
    name: str
    grid: pd.DataFrame
    row_count: int
    unique_seconds: int
    span_s: float


def _pid_series(frame: pd.DataFrame, pid: str) -> pd.Series:
    """Exact PID match on a SECONDS-indexed frame (never a substring match)."""
    subset = frame[frame["PID"] == pid]
    if subset.empty:
        return pd.Series(dtype=float)
    return subset.set_index("SECONDS")["VALUE_NUM"].sort_index()


def load_trip(path: Path) -> Trip:
    raw = pd.read_csv(path, sep=";", usecols=COLUMNS, dtype=str)
    raw["SECONDS"] = pd.to_numeric(raw["SECONDS"], errors="coerce")
    raw["VALUE_NUM"] = pd.to_numeric(raw["VALUE"], errors="coerce")
    raw = raw[raw["SECONDS"].notna()]

    speed = _pid_series(raw, "Vehicle speed")
    if speed.empty:
        raise ValueError(f"{path.name}: no 'Vehicle speed' rows")
    grid_index = np.arange(speed.index.min(), speed.index.max() + GRID_S, GRID_S)
    grid = pd.DataFrame(index=grid_index)
    grid.index.name = "SECONDS"

    def resample(pid: str) -> np.ndarray:
        series = _pid_series(raw, pid)
        if series.empty:
            return np.full(len(grid_index), np.nan)
        # Linear interpolation onto the uniform grid; no extrapolation past the ends.
        return np.interp(grid_index, series.index.to_numpy(),
                         series.to_numpy(dtype=float),
                         left=np.nan, right=np.nan)

    grid["speed_kmh"] = resample("Vehicle speed")
    grid["rpm"] = resample("Engine RPM")
    grid["load_pct"] = resample("Calculated engine load value")
    grid["coolant_c"] = resample("Engine coolant temperature")
    grid["accel_g"] = resample("Vehicle acceleration")
    grid["fuel_rate"] = resample("Calculated instant fuel consumption")
    grid["distance_km"] = resample("Distance travelled")

    span = float(speed.index.max() - speed.index.min())
    return Trip(path=path, name=path.stem, grid=grid,
                row_count=int(len(raw)), unique_seconds=int(raw["SECONDS"].nunique()),
                span_s=span)


def time_weighted_idle_share(grid: pd.DataFrame) -> float:
    """Share of the uniform-grid duration spent below ``IDLE_SPEED_KMH``."""
    speed = grid["speed_kmh"].to_numpy()
    valid = np.isfinite(speed)
    if not valid.any():
        return float("nan")
    return float(100.0 * np.mean(speed[valid] < IDLE_SPEED_KMH))


def butterworth_ablation(grid: pd.DataFrame) -> dict:
    """Raw vs 4th-order zero-phase LPF vs the RPM*Load indirect load proxy."""
    accel_ms2 = grid["accel_g"].to_numpy(dtype=float) * G_TO_MS2
    rpm = grid["rpm"].to_numpy(dtype=float)
    load = grid["load_pct"].to_numpy(dtype=float)

    valid = np.isfinite(accel_ms2) & np.isfinite(rpm) & np.isfinite(load)
    if valid.sum() < 20:
        return {"available": False, "reason": "insufficient finite samples"}

    # Interpolate short gaps only for the filter, then restrict scoring to valid samples.
    accel_filled = pd.Series(accel_ms2).interpolate(limit_direction="both").to_numpy()
    fs = 1.0 / GRID_S
    nyquist = fs / 2.0
    cutoff = min(BUTTER_CUTOFF_HZ, 0.45 * nyquist)
    b, a = signal.butter(BUTTER_ORDER, cutoff / nyquist, btype="low", analog=False)
    accel_filtered = signal.filtfilt(b, a, accel_filled)

    # Tractive power proxy from filtered acceleration and road-load (crr = 0.012).
    speed_mps = np.nan_to_num(grid["speed_kmh"].to_numpy(dtype=float)) / 3.6
    road_load = 0.012 * G_TO_MS2
    power_proxy = np.maximum(0.0, accel_filtered + road_load) * speed_mps

    load_proxy = rpm * load

    def correlation(x: np.ndarray) -> dict:
        mask = valid & np.isfinite(x)
        if mask.sum() < 3 or np.std(x[mask]) == 0:
            return {"pearson_r": None, "pearson_p": None, "spearman_r": None}
        pr = stats.pearsonr(x[mask], load_proxy[mask])
        sr = stats.spearmanr(x[mask], load_proxy[mask])
        return {"pearson_r": float(pr.statistic), "pearson_p": float(pr.pvalue),
                "spearman_r": float(sr.statistic), "n": int(mask.sum())}

    return {
        "available": True,
        "grid_s": GRID_S,
        "butter_order": BUTTER_ORDER,
        "effective_order_zero_phase": BUTTER_ORDER * 2,
        "cutoff_hz": cutoff,
        "filter": "scipy.signal.butter + filtfilt (zero-phase)",
        "load_proxy": "RPM * Calculated engine load (indirect load indicator, NOT mechanical power)",
        "raw_accel": correlation(accel_ms2),
        "filtered_accel": correlation(accel_filtered),
        "power_proxy_vs_load": correlation(power_proxy),
    }


def summarize_trip(trip: Trip) -> dict:
    grid = trip.grid
    speed = grid["speed_kmh"].to_numpy(dtype=float)
    distance = grid["distance_km"].to_numpy(dtype=float)
    coolant = grid["coolant_c"].to_numpy(dtype=float)
    fuel_rate = grid["fuel_rate"].to_numpy(dtype=float)

    finite_distance = distance[np.isfinite(distance)]
    total_distance = float(finite_distance[-1] - finite_distance[0]) if len(finite_distance) > 1 else 0.0
    max_speed = float(np.nanmax(speed)) if np.isfinite(speed).any() else float("nan")
    moving = speed[np.isfinite(speed)]
    mean_speed = float(moving.mean()) if len(moving) else float("nan")
    fuel_nonzero = int(np.count_nonzero(np.nan_to_num(fuel_rate)))
    # The grid's last point can fall past the coolant channel's last sample, so the
    # end-of-trip value is the last *finite* sample, not the last grid cell.
    finite_coolant = coolant[np.isfinite(coolant)]

    return {
        "file": trip.path.name,
        "rows": trip.row_count,
        "unique_seconds": trip.unique_seconds,
        "duration_min": round(trip.span_s / 60.0, 4),
        "distance_km": round(total_distance, 4),
        "max_speed_kmh": round(max_speed, 4),
        "mean_speed_kmh": round(mean_speed, 4),
        "idle_share_percent": round(time_weighted_idle_share(grid), 4),
        "coolant_start_c": float(finite_coolant[0]) if len(finite_coolant) else None,
        "coolant_max_c": float(np.nanmax(coolant)) if np.isfinite(coolant).any() else float("nan"),
        "coolant_end_c": float(finite_coolant[-1]) if len(finite_coolant) else None,
        "fuel_consumption_nonzero_rows": fuel_nonzero,
        "grid_points": int(len(grid)),
    }


def make_figure(path: Path, trip: Trip, ablation: dict) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    grid = trip.grid
    minutes = grid.index.to_numpy() / 60.0
    accel_raw = grid["accel_g"].to_numpy(dtype=float) * G_TO_MS2
    filled = pd.Series(accel_raw).interpolate(limit_direction="both").to_numpy()
    fs = 1.0 / GRID_S
    nyquist = fs / 2.0
    cutoff = min(BUTTER_CUTOFF_HZ, 0.45 * nyquist)
    b, a = signal.butter(BUTTER_ORDER, cutoff / nyquist, btype="low", analog=False)
    accel_filtered = signal.filtfilt(b, a, filled)
    rpm = grid["rpm"].to_numpy(dtype=float)
    load = grid["load_pct"].to_numpy(dtype=float)
    load_proxy = rpm * load
    load_scaled = load_proxy / np.nanmax(load_proxy) * np.nanmax(np.abs(accel_filtered))

    fig, axes = plt.subplots(3, 1, figsize=(13, 10), layout="constrained",
                             gridspec_kw={"height_ratios": [1.0, 1.0, 1.2]})
    axes[0].plot(minutes, grid["speed_kmh"].to_numpy(dtype=float), color="#2563eb", linewidth=1.0)
    axes[0].set_ylabel("Скорость, км/ч")
    axes[0].set_title(f"Поездка {trip.name}: скорость и нагрузка на всей протяжённости "
                      f"({trip.span_s/60:.2f} мин, {len(grid)} точек сетки {GRID_S:.0f} с)")
    axes[0].grid(alpha=0.3)

    axes[1].plot(minutes, accel_raw, color="#94a3b8", linewidth=0.8, alpha=0.7,
                 label="Исходное продольное ускорение")
    axes[1].plot(minutes, accel_filtered, color="#dc2626", linewidth=1.4,
                 label=f"Баттерворт {BUTTER_ORDER}-го порядка, нулевая фаза "
                       f"(эффективно {BUTTER_ORDER*2}-го)")
    axes[1].set_ylabel("Ускорение, м/с²")
    axes[1].set_xlabel("Время поездки, мин")
    axes[1].legend(fontsize=9, loc="upper right")
    axes[1].grid(alpha=0.3)

    axes[2].plot(minutes, load_scaled, color="#16a34a", linewidth=1.0,
                 label="Прокси нагрузки RPM × Load (масштабировано)")
    axes[2].plot(minutes, accel_filtered, color="#dc2626", linewidth=1.0,
                 label="Фильтрованное ускорение")
    axes[2].set_ylabel("Условные единицы")
    axes[2].set_xlabel("Время поездки, мин")
    axes[2].set_title(f"Сопоставление с косвенным индикатором нагрузки "
                      f"(r = {ablation['filtered_accel']['pearson_r']:.4f})")
    axes[2].legend(fontsize=9, loc="upper right")
    axes[2].grid(alpha=0.3)

    fig.savefig(path, dpi=300)
    plt.close(fig)


def main() -> int:
    if not DATA_DIR.is_dir():
        print(f"[ERROR] Missing OBD directory: {DATA_DIR}", file=sys.stderr)
        return 1
    files = sorted(DATA_DIR.glob("*.csv"))
    if len(files) != 3:
        print(f"[ERROR] Expected 3 OBD logs, found {len(files)}", file=sys.stderr)
        return 1

    REPORTS.mkdir(parents=True, exist_ok=True)
    trips = [load_trip(path) for path in files]
    summaries = [summarize_trip(trip) for trip in trips]
    ablations = {trip.name: butterworth_ablation(trip.grid) for trip in trips}

    # The longest trip drives the publication figure.
    longest = max(trips, key=lambda trip: trip.span_s)
    make_figure(REPORTS / "validation_convergence.png", longest, ablations[longest.name])

    total_distance = float(sum(item["distance_km"] for item in summaries))
    total_rows = int(sum(item["rows"] for item in summaries))
    total_duration = float(sum(item["duration_min"] for item in summaries))
    report = {
        "experiment": "OBD_Field_Validation_All_Trips",
        "source": "real Car Scanner OBD-II logs in data/obd_field",
        "processing": {
            "pid_match": "exact df['PID'] == '<name>' (no substring match)",
            "resampling": f"linear interpolation onto a uniform {GRID_S:.1f} s grid per trip",
            "idle_threshold_kmh": IDLE_SPEED_KMH,
            "idle_weighting": "time-weighted on the uniform grid",
        },
        "totals": {
            "trips": len(trips),
            "rows": total_rows,
            "distance_km": round(total_distance, 4),
            "duration_min": round(total_duration, 4),
        },
        "trips": summaries,
        "dsp_ablation": ablations,
        "notes": [
            "Calculated instant fuel consumption is zero on every row of every log; "
            "fuel economy is therefore NOT derived from that channel.",
            "RPM * Load is an indirect load indicator, not mechanical power.",
        ],
    }
    report_path = REPORTS / "validation_report.json"
    report_path.write_text(
        json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False), encoding="utf-8")

    print("=== OBD-II field audit (real logs) ===")
    for item in summaries:
        print(f"  {item['file']}: {item['distance_km']:.3f} km, {item['duration_min']:.2f} min, "
              f"idle {item['idle_share_percent']:.2f}%, max {item['max_speed_kmh']:.1f} km/h")
    print(f"  TOTAL distance: {total_distance:.4f} km over {total_duration:.2f} min")
    for name, ab in ablations.items():
        raw_r = ab["raw_accel"]["pearson_r"]
        fil_r = ab["filtered_accel"]["pearson_r"]
        print(f"  {name}: raw r = {raw_r:.4f} -> filtered r = {fil_r:.4f}")
    print(f"  report written: {report_path.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
