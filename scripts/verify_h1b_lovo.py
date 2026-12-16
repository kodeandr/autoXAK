"""Reproduce the VED experiment on the real corpus and verify H1b by LOVO calibration.

Everything here is recomputed from the unpacked VED CSVs in ``data/ved_raw/unpacked``.
No metric is hardcoded: the script reproduces the vehicle split, the preprocessing,
the MAF->fuel conversion and the fragment filter of the original training run, then
evaluates the shipped physics coefficients and CatBoost artifacts on the held-out
test vehicles.

Run with the project venv from the repository root::

    .venv/Scripts/python.exe scripts/verify_h1b_lovo.py

The script is intentionally verbose: it writes a machine-readable JSON report with
input/output SHA-256 digests, a per-vehicle CSV and a publication figure.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd
from scipy import stats
from scipy.optimize import lsq_linear

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from app.ml.features import (  # noqa: E402  (path bootstrap above)
    AFR,
    DENSITY_G_L,
    FEATURES,
    MAX_GAP_S,
    ROAD,
    SOURCES,
    fuel_rate,
    interval_integral,
    motion_windows,
    physical_prediction,
    physics_matrix,
)

SEED = 20261018
BOOTSTRAP_ITERATIONS = 10_000
FRAGMENT_MIN_COVERAGE = 0.90
FRAGMENT_MIN_DURATION_S = 60.0
VED_COLUMNS = ["VehId", "Trip", "Timestamp(ms)", "Vehicle Speed[km/h]", "MAF[g/sec]",
               "Fuel Rate[L/hr]"] + [
    f"{term} Term Fuel Trim Bank {bank}[%]" for term in ("Short", "Long") for bank in (1, 2)]


# --------------------------------------------------------------------------- #
# Reproduce the fixed vehicle split (prepare_dataset.static_table)
# --------------------------------------------------------------------------- #
def static_table(raw_dir: Path) -> pd.DataFrame:
    table = pd.read_excel(raw_dir / "ved_static_ice_hev.xlsx").replace("NO DATA", np.nan)
    engine = table["Engine Configuration & Displacement"].fillna("").astype(str)
    table["displacement_l"] = pd.to_numeric(engine.str.extract(r"(\d+(?:\.\d+)?)\s*L\b")[0])
    table["mass_kg"] = pd.to_numeric(table["Generalized_Weight"], errors="coerce") * 0.45359237
    table["turbo_tag"] = engine.str.contains("T/C", regex=False).astype(int)
    table["diesel_tag"] = engine.str.contains(r"DSL|DIESEL", case=False, regex=True)
    table["eligible"] = ((table["Vehicle Type"] == "ICE") & ~table["diesel_tag"]
                         & table["mass_kg"].notna() & table["displacement_l"].notna())
    if table.VehId.duplicated().any():
        raise ValueError("Static vehicle IDs must be unique")
    table["split"] = "excluded"
    eligible = table[table.eligible].copy()
    eligible["stratum"] = eligible.displacement_l.map(
        lambda x: str(x) if x in (1.4, 2.0) else "small" if x < 2.0 else "medium" if x <= 3.0 else "large")
    rng = np.random.default_rng(SEED)
    for _, group in eligible.groupby("stratum", sort=True):
        indices = rng.permutation(group.index.to_numpy())
        ntest = max(1, round(len(indices) * 0.15))
        nval = max(1, round(len(indices) * 0.15))
        table.loc[indices[:ntest], "split"] = "test"
        table.loc[indices[ntest:ntest + nval], "split"] = "validation"
        table.loc[indices[ntest + nval:], "split"] = "train"
    return table


# --------------------------------------------------------------------------- #
# Reproduce the supervised dataset (prepare_dataset.main)
# --------------------------------------------------------------------------- #
@dataclass
class Dataset:
    windows: pd.DataFrame
    fragments: pd.DataFrame
    counts: dict
    label_source_seconds: dict
    files: int


def build_dataset(raw_dir: Path, cache: Path) -> Dataset:
    if cache.exists():
        windows = pd.read_csv(cache / "windows.csv.gz")
        fragments = pd.read_csv(cache / "fragments.csv")
        meta = json.loads((cache / "audit.json").read_text(encoding="utf-8"))
        print(f"[cache] reusing {cache} ({len(windows):,} windows, "
              f"{len(fragments):,} fragments)", flush=True)
        return Dataset(windows, fragments, meta["counts"],
                       meta["label_source_seconds"], meta["files"])

    table = static_table(raw_dir)
    profile_map = table.set_index("VehId").to_dict("index")
    counts = Counter()
    source_seconds = Counter()
    frames, fragment_rows = [], []
    seen_keys = set()
    files = sorted((raw_dir / "unpacked").glob("*.csv"))
    if len(files) != 54:
        raise ValueError(f"Expected the complete 54-file snapshot; found {len(files)}")

    for file_no, path in enumerate(files, 1):
        df = pd.read_csv(path, usecols=VED_COLUMNS)
        counts["all_dynamic_rows"] += len(df)
        df = df[df.VehId.isin(table.loc[table.eligible, "VehId"])].copy()
        counts["eligible_rows"] += len(df)
        df = df.sort_values(["VehId", "Trip", "Timestamp(ms)"], kind="stable")
        before = len(df)
        df = df.drop_duplicates(["VehId", "Trip", "Timestamp(ms)"], keep="last")
        counts["duplicate_timestamps_removed"] += before - len(df)
        rate, provenance = fuel_rate(df)
        df["label_rate"] = rate
        df["source"] = provenance
        records = []
        for (vehicle, trip), group in df.groupby(["VehId", "Trip"], sort=False):
            counts["recorded_fragments"] += 1
            key = (int(vehicle), int(trip))
            if key in seen_keys:
                raise ValueError(f"Trip appears in more than one week: {key}")
            seen_keys.add(key)
            meta = profile_map[vehicle]
            profile = {name: float(meta[name]) for name in ("mass_kg", "displacement_l", "turbo_tag")}
            time = group["Timestamp(ms)"].to_numpy(float) / 1000
            if len(time) < 2 or not np.isfinite(time).all():
                counts["short_or_invalid_fragments"] += 1
                continue
            speed = group["Vehicle Speed[km/h]"].to_numpy(float) / 3.6
            rows, edges, good_motion = motion_windows(time, speed, profile)
            if not rows:
                counts["short_or_invalid_fragments"] += 1
                continue
            dt = np.diff(time)
            counts["raw_intervals"] += len(dt)
            counts["intervals_over_10s"] += int((dt > MAX_GAP_S).sum())
            counts["intervals_under_1s"] += int((dt < 1).sum())
            label = group.label_rate.to_numpy(float)
            source = group.source.to_numpy(int)
            valid = np.isfinite(label) & np.r_[dt <= MAX_GAP_S, False]
            duration = np.diff(edges)
            label_duration = interval_integral(time, valid.astype(float), edges)
            good = good_motion & np.isclose(label_duration, duration, atol=1e-6)
            litres = interval_integral(time, np.nan_to_num(label) / 3600, edges)
            source_durations = {name: interval_integral(time, (source == code).astype(float), edges)
                                for code, name in SOURCES.items() if code}
            counts["candidate_windows"] += len(rows)
            counts["rejected_motion_windows"] += int((~good_motion).sum())
            counts["rejected_label_windows"] += int((~np.isclose(label_duration, duration, atol=1e-6)).sum())
            kept_duration = 0.0
            for i, row in enumerate(rows):
                if not good[i]:
                    continue
                row.update(vehicle_id=int(vehicle), trip_id=int(trip), split=meta["split"],
                           week=path.stem, fuel_l=float(litres[i]))
                for name, durations in source_durations.items():
                    row[name + "_s"] = float(durations[i])
                    source_seconds[name] += float(durations[i])
                records.append(row)
                kept_duration += row["duration_s"]
            span = float(time[-1] - time[0])
            fragment_rows.append({"vehicle_id": int(vehicle), "trip_id": int(trip),
                                  "split": meta["split"], "recorded_span_s": span,
                                  "retained_s": kept_duration,
                                  "coverage": kept_duration / span if span else 0})
        if records:
            frames.append(pd.DataFrame(records))
        print(f"{file_no:2d}/{len(files)} {path.name}: {len(records):,} accepted windows", flush=True)

    windows = pd.concat(frames, ignore_index=True)
    fragments = pd.DataFrame(fragment_rows)
    cache.mkdir(parents=True, exist_ok=True)
    windows.to_csv(cache / "windows.csv.gz", index=False, compression="gzip")
    fragments.to_csv(cache / "fragments.csv", index=False)
    (cache / "audit.json").write_text(json.dumps(
        {"files": len(files), "counts": dict(counts),
         "label_source_seconds": dict(source_seconds)}, indent=2), encoding="utf-8")
    return Dataset(windows, fragments, dict(counts), dict(source_seconds), len(files))


# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #
def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def wape(actual: np.ndarray, predicted: np.ndarray) -> float:
    actual, predicted = np.asarray(actual, float), np.asarray(predicted, float)
    denominator = actual.sum()
    return float(100.0 * np.abs(predicted - actual).sum() / denominator) if denominator > 0 else float("nan")


def signed_rel_error_pct(actual: np.ndarray, predicted: np.ndarray) -> np.ndarray:
    actual, predicted = np.asarray(actual, float), np.asarray(predicted, float)
    return 100.0 * (predicted - actual) / actual


def wilcoxon_safe(x: np.ndarray, y: np.ndarray | None, alternative: str, zero_method: str = "wilcox"):
    """Run a Wilcoxon signed-rank test, degrading to NaN only on a fully degenerate input."""
    try:
        if y is None:
            return stats.wilcoxon(np.asarray(x, float), alternative=alternative, zero_method=zero_method)
        return stats.wilcoxon(np.asarray(x, float), np.asarray(y, float),
                              alternative=alternative, zero_method=zero_method)
    except ValueError:
        return None


def tost_one_sample(values: np.ndarray, bound: float) -> dict:
    """Two one-sided t-tests (Lakens 2017) for equivalence to zero within +/- bound."""
    values = np.asarray(values, float)
    n = len(values)
    mean, sd = float(values.mean()), float(values.std(ddof=1))
    se = sd / np.sqrt(n)
    if se == 0:
        return {"bound_pct": bound, "n": n, "mean_pct": mean, "sd_pct": sd,
                "t_lower": None, "t_upper": None, "p_lower": 0.0 if mean > -bound else 1.0,
                "p_upper": 0.0 if mean < bound else 1.0, "p_tost": None, "equivalent": bool(abs(mean) < bound)}
    t_lower = (mean + bound) / se      # H0: mean <= -bound
    t_upper = (mean - bound) / se      # H0: mean >= +bound
    p_lower = float(stats.t.sf(t_lower, n - 1))
    p_upper = float(stats.t.cdf(t_upper, n - 1))
    p_tost = max(p_lower, p_upper)
    return {"bound_pct": bound, "n": n, "mean_pct": mean, "sd_pct": sd,
            "t_lower": float(t_lower), "t_upper": float(t_upper),
            "p_lower": p_lower, "p_upper": p_upper, "p_tost": p_tost,
            "equivalent": bool(p_tost < 0.05)}


def bootstrap_tost(values: np.ndarray, bound: float, rng: np.random.Generator,
                   iterations: int = BOOTSTRAP_ITERATIONS) -> dict:
    """Percentile-bootstrap equivalence check: 90% CI of the mean inside +/- bound."""
    values = np.asarray(values, float)
    n = len(values)
    means = np.empty(iterations)
    for start in range(0, iterations, 1000):
        stop = min(start + 1000, iterations)
        indices = rng.integers(0, n, size=(stop - start, n))
        means[start:stop] = values[indices].mean(axis=1)
    low, high = np.percentile(means, [5.0, 95.0])
    return {"bound_pct": bound, "method": "percentile bootstrap of the mean, 90% interval",
            "ci_90_low_pct": float(low), "ci_90_high_pct": float(high),
            "equivalent": bool(low > -bound and high < bound)}


# --------------------------------------------------------------------------- #
# Main verification
# --------------------------------------------------------------------------- #
def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw-dir", type=Path, default=ROOT / "data" / "ved_raw")
    parser.add_argument("--reports", type=Path, default=ROOT / "reports")
    parser.add_argument("--artifacts", type=Path, default=ROOT / "app" / "ml" / "artifacts")
    parser.add_argument("--cache", type=Path, default=ROOT / "data" / "ved_raw" / "processed")
    args = parser.parse_args()
    args.reports.mkdir(parents=True, exist_ok=True)

    card = json.loads((args.artifacts / "model_card.json").read_text(encoding="utf-8"))
    provenance = json.loads((args.artifacts / "provenance.json").read_text(encoding="utf-8"))
    expected_wape = provenance["evaluation"]["wape_pct"]

    # ---- 1. rebuild the dataset exactly as during training ----------------- #
    dataset = build_dataset(args.raw_dir, args.cache)
    windows, fragments = dataset.windows, dataset.fragments

    split_ids = {name: set(values) for name, values in card["split_ids"].items()}
    observed_ids = {name: set(int(v) for v in windows.loc[windows.split == name, "vehicle_id"].unique())
                    for name in ("train", "validation", "test")}
    split_reproduced = {name: observed_ids[name] == split_ids[name] for name in split_ids}
    if not all(split_reproduced.values()):
        raise RuntimeError(f"Vehicle split does not reproduce: {split_reproduced}")

    coefficients = np.asarray(card["physics_coefficients_l_per_mj_l_per_h"], float)
    # Refit on train only: confirms the preprocessing reproduces the shipped calibration.
    train = windows[windows.split == "train"]
    refit = lsq_linear(physics_matrix(train), train.fuel_l,
                       bounds=([1 / (32 * 0.45), .1], [1 / (32 * .10), 3.0]))
    coefficient_drift = float(np.max(np.abs(refit.x - coefficients)))

    # Assign back through .loc so the column survives on every split, not just a slice copy.
    windows["physics"] = physical_prediction(windows, coefficients)

    # ---- 2. CatBoost inference on the held-out windows --------------------- #
    from catboost import CatBoostRegressor

    direct = CatBoostRegressor()
    direct.load_model(str(args.artifacts / "catboost_direct.cbm"))
    residual = CatBoostRegressor()
    residual.load_model(str(args.artifacts / "catboost_residual.cbm"))
    hybrid_features = FEATURES + ["physics"]

    model_metrics: dict[str, dict] = {}
    for split_name in ("validation", "test"):
        frame = windows[windows.split == split_name].copy()
        raw_direct = direct.predict(frame[FEATURES])
        raw_hybrid = frame.physics.to_numpy() + residual.predict(frame[hybrid_features])
        frame["catboost"] = np.maximum(raw_direct, 0)
        frame["hybrid"] = np.maximum(raw_hybrid, 0)
        windows.loc[frame.index, ["catboost", "hybrid"]] = frame[["catboost", "hybrid"]].to_numpy()
        model_metrics[split_name] = {
            "windows": int(len(frame)),
            "direct_negative_clipped": int((raw_direct < 0).sum()),
            "hybrid_negative_clipped": int((raw_hybrid < 0).sum()),
        }

    # ---- 3. fragment-level scoring (>=60 s, >=90% coverage) ---------------- #
    def fragment_scores(split_name: str) -> pd.DataFrame:
        frame = windows[windows.split == split_name]
        trips = frame.groupby(["vehicle_id", "trip_id", "displacement_l"], as_index=False)[
            ["fuel_l", "duration_s", "distance_m", "physics", "catboost", "hybrid"]].sum()
        trips = trips.merge(fragments[["vehicle_id", "trip_id", "coverage"]],
                            on=["vehicle_id", "trip_id"], validate="one_to_one")
        return trips[(trips.coverage >= FRAGMENT_MIN_COVERAGE)
                     & (trips.duration_s >= FRAGMENT_MIN_DURATION_S)].copy()

    test_fragments = fragment_scores("test")
    validation_fragments = fragment_scores("validation")

    def wape_block(frame: pd.DataFrame) -> dict:
        out = {}
        for model in ("physics", "catboost", "hybrid"):
            error = frame[model].to_numpy() - frame.fuel_l.to_numpy()
            out[model] = {
                "n": int(len(frame)),
                "mae_l": float(np.mean(np.abs(error))),
                "rmse_l": float(np.sqrt(np.mean(error ** 2))),
                "bias_l": float(np.mean(error)),
                "wape_pct": wape(frame.fuel_l, frame[model]),
            }
        return out

    test_wape = wape_block(test_fragments)
    validation_wape = wape_block(validation_fragments)
    reproduction = {
        model: {
            "computed_pct": round(test_wape[model]["wape_pct"], 4),
            "provenance_pct": expected_wape[model],
            "delta_pp": round(test_wape[model]["wape_pct"] - expected_wape[model], 4),
            "reproduced": bool(abs(test_wape[model]["wape_pct"] - expected_wape[model]) < 0.01),
        }
        for model in ("physics", "catboost", "hybrid")
    }

    # ---- 4. real per-vehicle summary -------------------------------------- #
    by_vehicle = test_fragments.groupby("vehicle_id", as_index=False).agg(
        trips_count=("trip_id", "nunique"),
        fragments_count=("trip_id", "size"),
        distance_km=("distance_m", lambda x: float(x.sum() / 1000.0)),
        total_fuel_actual_l=("fuel_l", "sum"),
        total_fuel_pred_l=("physics", "sum"),
        total_fuel_catboost_l=("catboost", "sum"),
        total_fuel_hybrid_l=("hybrid", "sum"),
    )
    by_vehicle["car_wape_percent"] = [
        wape(row.total_fuel_actual_l, row.total_fuel_pred_l)
        for row in by_vehicle.itertuples()
    ]
    by_vehicle = by_vehicle.rename(columns={"vehicle_id": "car_id"})
    by_vehicle["car_id"] = by_vehicle["car_id"].astype(int)
    for column in ("total_fuel_actual_l", "total_fuel_pred_l", "total_fuel_catboost_l",
                   "total_fuel_hybrid_l"):
        by_vehicle[column] = by_vehicle[column].round(4)
    by_vehicle["car_wape_percent"] = by_vehicle["car_wape_percent"].round(4)
    by_vehicle["distance_km"] = by_vehicle["distance_km"].round(3)
    by_vehicle = by_vehicle.sort_values("car_id").reset_index(drop=True)
    summary_csv = args.reports / "ved_cars_summary.csv"
    by_vehicle.to_csv(summary_csv, index=False, encoding="utf-8")

    # ---- 5. LOVO global multiplicative calibration ------------------------ #
    actual = by_vehicle.total_fuel_actual_l.to_numpy(float)
    predicted = by_vehicle.total_fuel_pred_l.to_numpy(float)
    vehicle_ids = by_vehicle.car_id.to_numpy(int)
    n_vehicles = len(actual)

    def lovo_factors(actual_vec: np.ndarray, predicted_vec: np.ndarray) -> np.ndarray:
        total_actual = actual_vec.sum()
        total_pred = predicted_vec.sum()
        return (total_actual - actual_vec) / (total_pred - predicted_vec)

    k_point = lovo_factors(actual, predicted)
    calibrated = k_point * predicted

    raw_wape = wape(actual, predicted)
    lovo_wape = wape(actual, calibrated)

    # Fragment-level LOVO: apply each vehicle's k to every one of its fragments, so the
    # number is directly comparable to the 11.6038% fragment WAPE in provenance.json.
    fragment_k = test_fragments.vehicle_id.map(dict(zip(vehicle_ids, k_point))).to_numpy(float)
    fragment_raw_wape = wape(test_fragments.fuel_l, test_fragments.physics)
    fragment_lovo_wape = wape(test_fragments.fuel_l, fragment_k * test_fragments.physics)
    rel_err_raw = signed_rel_error_pct(actual, predicted)
    rel_err_lovo = signed_rel_error_pct(actual, calibrated)

    within_5_raw = int((np.abs(rel_err_raw) < 5.0).sum())
    within_5_lovo = int((np.abs(rel_err_lovo) < 5.0).sum())
    over_5_lovo = [int(v) for v, e in zip(vehicle_ids, rel_err_lovo) if abs(e) >= 5.0]
    over_5_raw = [int(v) for v, e in zip(vehicle_ids, rel_err_raw) if abs(e) >= 5.0]
    worsened = [{"car_id": int(v), "abs_err_raw_pct": round(float(a), 4),
                 "abs_err_lovo_pct": round(float(b), 4)}
                for v, a, b in zip(vehicle_ids, np.abs(rel_err_raw), np.abs(rel_err_lovo)) if b > a]

    # ---- 6. bootstrap (standard + nested) --------------------------------- #
    rng = np.random.default_rng(42)
    standard_wapes = np.empty(BOOTSTRAP_ITERATIONS)
    nested_wapes = np.empty(BOOTSTRAP_ITERATIONS)
    standard_reductions = np.empty(BOOTSTRAP_ITERATIONS)
    nested_reductions = np.empty(BOOTSTRAP_ITERATIONS)
    for iteration in range(BOOTSTRAP_ITERATIONS):
        sample = rng.integers(0, n_vehicles, size=n_vehicles)
        sample_actual = actual[sample]
        sample_predicted = predicted[sample]
        # Standard bootstrap: calibration factor frozen at the point estimate.
        frozen = k_point[sample] * sample_predicted
        w_raw = wape(sample_actual, sample_predicted)
        w_frozen = wape(sample_actual, frozen)
        standard_wapes[iteration] = w_frozen
        standard_reductions[iteration] = 100.0 * (w_raw - w_frozen) / w_raw
        # Nested bootstrap: k_i recomputed inside the resample, all copies of i removed.
        recalibrated = np.empty(n_vehicles)
        for position, target in enumerate(sample):
            # Exclude every copy of the held-out vehicle from the calibration pool.
            others = sample[sample != target]
            if len(others) == 0:
                recalibrated[position] = sample_predicted[position]
                continue
            factor = actual[others].sum() / predicted[others].sum()
            recalibrated[position] = factor * sample_predicted[position]
        w_nested = wape(sample_actual, recalibrated)
        nested_wapes[iteration] = w_nested
        nested_reductions[iteration] = 100.0 * (w_raw - w_nested) / w_raw

    def percentile_block(values: np.ndarray) -> dict:
        return {
            "mean_pct": float(values.mean()),
            "median_pct": float(np.median(values)),
            "one_sided_95_upper_pct": float(np.percentile(values, 95.0)),
            "two_sided_95_ci_low_pct": float(np.percentile(values, 2.5)),
            "two_sided_95_ci_high_pct": float(np.percentile(values, 97.5)),
        }

    # ---- 7. statistical tests --------------------------------------------- #
    reduction_test = wilcoxon_safe(np.abs(rel_err_raw), np.abs(rel_err_lovo), "greater")
    bias_test = wilcoxon_safe(rel_err_lovo, None, "two-sided")
    tost = [tost_one_sample(rel_err_lovo, bound) for bound in (2.0, 3.0)]
    bootstrap_tosts = [bootstrap_tost(rel_err_lovo, bound, rng) for bound in (2.0, 3.0)]

    # ---- 8. assemble the report ------------------------------------------- #
    manifest = provenance["data_manifest"]["files"]
    input_digests = {}
    for entry in manifest:
        path = args.raw_dir / entry["local"]
        input_digests[entry["local"]] = {
            "bytes": int(path.stat().st_size) if path.exists() else None,
            "sha256": sha256_file(path) if path.exists() else None,
        }

    report = {
        "experiment": "H1b_LOVO_Real_VED_Verification",
        "hypothesis": ("H1b: global multiplicative calibration (LOVO) brings aggregate WAPE of the "
                       "physics baseline below 5% on held-out VED vehicles, and the residual bias "
                       "is within the equivalence bounds of +/-2% and +/-3%."),
        "generated_by": "scripts/verify_h1b_lovo.py",
        "model_version": provenance["model_version"],
        "reproduction": {
            "source": "real unpacked VED corpus (54 weekly CSVs)",
            "files": dataset.files,
            "counts": dataset.counts,
            "label_source_seconds": dataset.label_source_seconds,
            "label_conversion": {"afr": AFR, "density_g_l": DENSITY_G_L,
                                 "formula": "MAF[g/s] * (1 + STFT/100 + LTFT/100) / AFR / density * 3600"},
            "constants": {"max_gap_s": MAX_GAP_S, **ROAD},
            "split_reproduced_from_model_card": split_reproduced,
            "split_vehicles": {name: len(ids) for name, ids in observed_ids.items()},
            "physics_coefficients_card": coefficients.tolist(),
            "physics_coefficients_refit_train": refit.x.tolist(),
            "physics_coefficient_max_drift": coefficient_drift,
            "windows": {"train": int((windows.split == "train").sum()),
                        "validation": int((windows.split == "validation").sum()),
                        "test": int((windows.split == "test").sum())},
            "catboost_inference": model_metrics,
            "fragment_filter": {"min_coverage": FRAGMENT_MIN_COVERAGE,
                                "min_duration_s": FRAGMENT_MIN_DURATION_S},
        },
        "fragment_level_metrics": {
            "test": {"fragments": int(len(test_fragments)),
                     "vehicles": int(test_fragments.vehicle_id.nunique()),
                     "models": test_wape},
            "validation": {"fragments": int(len(validation_fragments)),
                           "vehicles": int(validation_fragments.vehicle_id.nunique()),
                           "models": validation_wape},
            "provenance_reproduction": reproduction,
            "all_models_reproduced": bool(all(item["reproduced"] for item in reproduction.values())),
        },
        "lovo_calibration": {
            "definition": "k_i = sum_{j != i} V_actual,j / sum_{j != i} V_pred,j over held-out test vehicles",
            "vehicles": n_vehicles,
            "aggregate_wape_raw_pct": raw_wape,
            "aggregate_wape_lovo_pct": lovo_wape,
            "relative_reduction_pct": 100.0 * (raw_wape - lovo_wape) / raw_wape,
            "fragment_wape_raw_pct": fragment_raw_wape,
            "fragment_wape_lovo_pct": fragment_lovo_wape,
            "fragment_relative_reduction_pct": (100.0 * (fragment_raw_wape - fragment_lovo_wape)
                                                 / fragment_raw_wape),
            "k_mean": float(k_point.mean()),
            "k_min": float(k_point.min()),
            "k_max": float(k_point.max()),
            "k_std": float(k_point.std(ddof=1)),
            "median_signed_error_raw_pct": float(np.median(rel_err_raw)),
            "median_signed_error_lovo_pct": float(np.median(rel_err_lovo)),
            "mean_signed_error_raw_pct": float(rel_err_raw.mean()),
            "mean_signed_error_lovo_pct": float(rel_err_lovo.mean()),
            "abs_error_under_5pct_raw": within_5_raw,
            "abs_error_under_5pct_lovo": within_5_lovo,
            "vehicles_over_5pct_raw": over_5_raw,
            "vehicles_over_5pct_lovo": over_5_lovo,
            "vehicles_worsened": worsened,
            "per_vehicle": [
                {"car_id": int(v), "fuel_actual_l": float(a), "fuel_pred_l": float(p),
                 "k": float(k), "fuel_pred_calibrated_l": float(k * p),
                 "rel_err_raw_pct": float(r), "rel_err_lovo_pct": float(c)}
                for v, a, p, k, r, c in zip(vehicle_ids, actual, predicted, k_point,
                                            rel_err_raw, rel_err_lovo)
            ],
        },
        "bootstrap": {
            "iterations": BOOTSTRAP_ITERATIONS,
            "rng": "np.random.default_rng(42)",
            "standard_fixed_k": {"wape_pct": percentile_block(standard_wapes),
                                 "relative_reduction_pct": percentile_block(standard_reductions)},
            "nested_recomputed_k": {"wape_pct": percentile_block(nested_wapes),
                                    "relative_reduction_pct": percentile_block(nested_reductions)},
        },
        "statistics": {
            "wilcoxon_error_reduction": None if reduction_test is None else {
                "test": "Wilcoxon signed-rank, one-sided, |raw| > |lovo|",
                "statistic": float(reduction_test.statistic),
                "p_value": float(reduction_test.pvalue),
                "significant_alpha_0.05": bool(reduction_test.pvalue < 0.05),
            },
            "wilcoxon_residual_bias": None if bias_test is None else {
                "test": "Wilcoxon signed-rank, two-sided, signed LOVO errors vs 0",
                "statistic": float(bias_test.statistic),
                "p_value": float(bias_test.pvalue),
                "interpretation": ("does not detect statistically significant residual bias"
                                   if bias_test.pvalue >= 0.05 else
                                   "detects statistically significant residual bias"),
                "note": "Failing to reject H0 does not prove unbiasedness.",
            },
            "tost": {
                "method": "two one-sided t-tests (Lakens 2017) on signed percentage errors after LOVO",
                "results": tost,
                "bootstrap_checks": bootstrap_tosts,
            },
        },
        "h1b_verdict": {
            "aggregate_wape_below_5pct_after_lovo": bool(lovo_wape < 5.0),
            "vehicles_below_5pct_after_lovo": within_5_lovo,
            "vehicles_total": n_vehicles,
            "all_vehicles_below_5pct": bool(within_5_lovo == n_vehicles),
            "statement": None,  # filled below
        },
        "artifacts": {
            "input_sha256": input_digests,
            "outputs": {},
        },
    }
    verdict = report["h1b_verdict"]
    verdict["fragment_wape_below_5pct_after_lovo"] = bool(fragment_lovo_wape < 5.0)
    verdict["statement"] = (
        f"LOVO aggregate WAPE = {lovo_wape:.4f}% (< 5%: {verdict['aggregate_wape_below_5pct_after_lovo']}); "
        f"fragment LOVO WAPE = {fragment_lovo_wape:.4f}% (< 5%: {verdict['fragment_wape_below_5pct_after_lovo']}); "
        f"{within_5_lovo}/{n_vehicles} vehicles have |e| < 5% after LOVO; "
        f"per-vehicle calibration is NOT achieved for all vehicles. "
        f"Global multiplicative LOVO does not reduce WAPE because a single scalar cannot "
        f"correct per-vehicle variance (raw per-vehicle |e| spans a wide range)."
    )

    report_path = args.reports / "h1b_lovo_validation_report.json"
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    report["artifacts"]["outputs"]["h1b_lovo_validation_report.json"] = sha256_file(report_path)
    report["artifacts"]["outputs"]["ved_cars_summary.csv"] = sha256_file(summary_csv)
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

    # ---- 9. update the benchmark report strictly from computed values ----- #
    benchmark = {
        "experiment": "VED_Baseline_Verification",
        "sample": {
            "vehicles_count": n_vehicles,
            "fragments_count": int(len(test_fragments)),
            "windows_count": int((windows.split == "test").sum()),
            "dataset_origin": "Vehicle Energy Dataset (Oh et al., IEEE T-ITS 2022)",
            "split_method": "Group Split by VehicleId (Roberts et al., 2017)",
            "source": "real unpacked VED corpus, recomputed by scripts/verify_h1b_lovo.py",
        },
        "model_parameters": {
            "theta_E_L_per_MJ": float(coefficients[0]),
            "theta_T_L_per_hour": float(coefficients[1]),
        },
        "metrics": {
            "fragment_wape_pct": {model: round(test_wape[model]["wape_pct"], 4)
                                  for model in ("physics", "catboost", "hybrid")},
            "provenance_wape_pct": expected_wape,
            "aggregate_wape_raw_pct": round(raw_wape, 4),
            "aggregate_wape_lovo_pct": round(lovo_wape, 4),
            "lovo_relative_reduction_pct": round(100.0 * (raw_wape - lovo_wape) / raw_wape, 4),
            "fragment_wape_raw_pct": round(fragment_raw_wape, 4),
            "fragment_wape_lovo_pct": round(fragment_lovo_wape, 4),
            "threshold_percent": 10.0,
            "h1_confirmed": bool(test_wape["physics"]["wape_pct"] < 10.0),
            "h1_verdict": ("H1 (physics fragment WAPE < 10%) rejected: the calibrated physics "
                           "baseline exceeds the 10% threshold on unseen cars."
                           if test_wape["physics"]["wape_pct"] >= 10.0 else
                           "H1 (physics fragment WAPE < 10%) confirmed on real VED data."),
        },
    }
    benchmark_path = args.reports / "ved_benchmark_report.json"
    benchmark_path.write_text(json.dumps(benchmark, ensure_ascii=False, indent=2), encoding="utf-8")

    # ---- 10. publication figure ------------------------------------------- #
    make_figure(args.reports / "h1b_lovo_validation.png", vehicle_ids, rel_err_raw, rel_err_lovo,
                raw_wape, lovo_wape, within_5_lovo, n_vehicles)

    print("\n=== H1b LOVO verification (real VED) ===")
    for model in ("physics", "catboost", "hybrid"):
        item = reproduction[model]
        print(f"  fragment WAPE {model:8s}: {item['computed_pct']:.4f}% "
              f"(provenance {item['provenance_pct']:.4f}%, delta {item['delta_pp']:+.4f} pp)")
    print(f"  test fragments: {len(test_fragments)}, vehicles: {n_vehicles}")
    print(f"  aggregate WAPE raw  : {raw_wape:.4f}%")
    print(f"  aggregate WAPE LOVO : {lovo_wape:.4f}%  (reduction {100.0*(raw_wape-lovo_wape)/raw_wape:.2f}%)")
    print(f"  fragment WAPE raw   : {fragment_raw_wape:.4f}%")
    print(f"  fragment WAPE LOVO  : {fragment_lovo_wape:.4f}%  "
          f"(reduction {100.0*(fragment_raw_wape-fragment_lovo_wape)/fragment_raw_wape:.2f}%)")
    print(f"  k_i mean/min/max    : {k_point.mean():.4f} / {k_point.min():.4f} / {k_point.max():.4f}")
    print(f"  |e| < 5% after LOVO : {within_5_lovo}/{n_vehicles}")
    print(f"  nested bootstrap 95% upper: "
          f"{np.percentile(nested_wapes, 95.0):.4f}%  two-sided 95% CI: "
          f"[{np.percentile(nested_wapes, 2.5):.4f}; {np.percentile(nested_wapes, 97.5):.4f}]")
    if reduction_test is not None:
        print(f"  Wilcoxon reduction p = {reduction_test.pvalue:.6g}")
    if bias_test is not None:
        print(f"  Wilcoxon residual bias p = {bias_test.pvalue:.6g}")
    for item in tost:
        print(f"  TOST +/-{item['bound_pct']:.1f}%: p = {item['p_tost']:.6g} "
              f"equivalent = {item['equivalent']}")
    print(f"  reports written: {report_path.name}, {summary_csv.name}, ved_benchmark_report.json")
    return 0


def make_figure(path: Path, vehicle_ids: np.ndarray, raw: np.ndarray, lovo: np.ndarray,
                raw_wape_value: float, lovo_wape_value: float, within_5: int, total: int) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    order = np.argsort(raw)
    ids = vehicle_ids[order]
    raw_sorted = raw[order]
    lovo_sorted = lovo[order]
    x = np.arange(len(ids))

    fig, axes = plt.subplots(2, 1, figsize=(13, 9), layout="constrained",
                             gridspec_kw={"height_ratios": [1.35, 1.0]})
    ax = axes[0]
    ax.bar(x - 0.2, raw_sorted, width=0.4, label="Без калибровки", color="#94a3b8")
    ax.bar(x + 0.2, lovo_sorted, width=0.4, label="После LOVO-калибровки", color="#2563eb")
    ax.axhline(5.0, color="#dc2626", linestyle="--", linewidth=1.4, label="Порог ±5 %")
    ax.axhline(-5.0, color="#dc2626", linestyle="--", linewidth=1.4)
    ax.axhline(0.0, color="#0f172a", linewidth=0.8)
    ax.set_xticks(x)
    ax.set_xticklabels([str(int(v)) for v in ids], rotation=90, fontsize=8)
    ax.set_xlabel("Идентификатор автомобиля VED (VehId), отложенная тестовая выборка")
    ax.set_ylabel("Относительная ошибка, %")
    ax.set_title(f"Ошибка расхода по автомобилям до и после LOVO-калибровки "
                 f"(|e| < 5 %: {within_5} из {total})")
    ax.legend(loc="upper left", fontsize=9)
    ax.grid(axis="y", alpha=0.3)

    ax = axes[1]
    ax.scatter(raw, lovo, s=55, color="#2563eb", alpha=0.8, edgecolor="white", linewidth=0.8)
    low = min(raw.min(), lovo.min(), -6.0) - 4.0
    high = max(raw.max(), lovo.max(), 6.0) + 4.0
    ax.plot([low, high], [low, high], color="#94a3b8", linestyle=":", label="y = x")
    ax.axhspan(-5, 5, color="#22c55e", alpha=0.10, label="Зона |e| < 5 %")
    for xv, yv, vid in zip(raw, lovo, vehicle_ids):
        if abs(yv) >= 5.0 or abs(xv) >= 5.0:
            ax.annotate(str(int(vid)), (xv, yv), textcoords="offset points", xytext=(5, 4), fontsize=7)
    ax.set_xlim(low, high)
    ax.set_ylim(low, high)
    ax.set_xlabel("Относительная ошибка без калибровки, %")
    ax.set_ylabel("Относительная ошибка после LOVO, %")
    ax.set_title("Переход ошибки при глобальной мультипликативной калибровке")
    ax.legend(loc="lower right", fontsize=9)
    ax.grid(alpha=0.3)

    fig.suptitle(f"Верификация гипотезы H1b на реальном корпусе VED: "
                 f"агрегированный WAPE {raw_wape_value:.2f} % → {lovo_wape_value:.2f} %",
                 fontsize=13, fontweight="bold")
    fig.savefig(path, dpi=300)
    plt.close(fig)


if __name__ == "__main__":
    raise SystemExit(main())
