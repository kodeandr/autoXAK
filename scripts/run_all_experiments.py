"""Run the real-data research experiments that back the NIR 3 evidence base.

The legacy synthetic benches (``exp1`` VED simulation, ``exp4`` calibration stand) are
archived in ``scripts/archive`` and deliberately excluded. Each experiment here reads
only the real inputs in ``data/ved_raw`` and ``data/obd_field``.

Usage (from the repository root)::

    .venv/Scripts/python.exe scripts/run_all_experiments.py

The VED verification needs the unpacked corpus and takes several minutes on a warm
cache; it is skipped with a clear message when ``data/ved_raw/unpacked`` is missing.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PYTHON = sys.executable


def run(script: Path) -> bool:
    print(f"\n{'=' * 78}\n>>> {script.relative_to(ROOT)}\n{'=' * 78}", flush=True)
    if not script.exists():
        print(f"[SKIP] missing {script}", flush=True)
        return False
    result = subprocess.run([PYTHON, str(script)], cwd=ROOT)
    if result.returncode != 0:
        print(f"[FAIL] {script.name} exited with {result.returncode}", flush=True)
        return False
    return True


def main() -> int:
    print("autoXAK: real-data experiment suite for NIR 3")
    results = {}

    if (ROOT / "data" / "ved_raw" / "unpacked").is_dir():
        results["VED / H1b LOVO"] = run(ROOT / "scripts" / "verify_h1b_lovo.py")
    else:
        print("[SKIP] data/ved_raw/unpacked is missing; run the VED extraction first.")
        results["VED / H1b LOVO"] = False

    results["OBD-II field audit"] = run(ROOT / "scripts" / "exp2_obd_field_audit.py")
    results["WearEngine tribology"] = run(ROOT / "scripts" / "exp3_wearengine_tribology.py")
    results["DSP performance"] = run(ROOT / "scripts" / "exp5_dsp_performance.py")
    results["Powertrain scenario"] = run(ROOT / "research" / "powertrain_models.py")

    print(f"\n{'=' * 78}\nSUMMARY\n{'=' * 78}")
    for name, ok in results.items():
        print(f"  [{'OK' if ok else 'SKIP/FAIL'}] {name}")
    print("\nArtifacts are in ./reports/\n")
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
