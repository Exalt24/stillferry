"""Sample the app's memory from `adb shell dumpsys meminfo` while a test runs and write the peak.

    python tools/meminfo_sampler.py --out docs/test-runs/meminfo-bounded.json [--serial emulator-5556]
                                    [--package dev.exalt24.stillferry] [--seconds 600] [--interval 2]
                                    [--label bounded]

Samples every `interval` seconds until `seconds` pass or the stop file named by `--stop-file` appears,
then writes every sample plus the peak of TOTAL PSS, Java heap and native heap (all in kB, as dumpsys
prints them). Standard library only.
"""
import argparse
import json
import pathlib
import subprocess
import sys
import time

DEFAULT_ADB = "C:/Android/sdk/platform-tools/adb.exe"


def read_meminfo(adb, serial, package):
    cmd = [adb] + (["-s", serial] if serial else []) + ["shell", "dumpsys", "meminfo", package]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=60).stdout
    except subprocess.TimeoutExpired:
        return None
    return parse(out)


def parse(text):
    """Pull TOTAL PSS, Java Heap and Native Heap (kB) from the App Summary or the table."""
    result = {}
    labels = (("java_heap_kb", "Java Heap:"), ("native_heap_kb", "Native Heap:"), ("graphics_kb", "Graphics:"))
    for raw in text.splitlines()[:400]:
        line = raw.strip()[:200]
        parts = line.split()
        if line.startswith("TOTAL PSS:") and len(parts) > 2 and parts[2].isdigit():
            result["total_pss_kb"] = int(parts[2])
        elif parts[:1] == ["TOTAL"] and len(parts) > 1 and parts[1].isdigit():
            result.setdefault("total_pss_kb", int(parts[1]))
        for key, label in labels:
            if line.startswith(label):
                rest = line[len(label):].split()
                if rest and rest[0].isdigit():
                    result.setdefault(key, int(rest[0]))
    return result if "total_pss_kb" in result else None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--serial", default="")
    ap.add_argument("--adb", default=DEFAULT_ADB)
    ap.add_argument("--package", default="dev.exalt24.stillferry")
    ap.add_argument("--seconds", type=int, default=600)
    ap.add_argument("--interval", type=float, default=2.0)
    ap.add_argument("--label", default="")
    ap.add_argument("--stop-file", default="")
    a = ap.parse_args()
    stop = pathlib.Path(a.stop_file) if a.stop_file else None
    samples = []
    started = time.time()
    while time.time() - started < a.seconds:
        if stop and stop.exists():
            break
        row = read_meminfo(a.adb, a.serial, a.package)
        if row:
            row["t_s"] = round(time.time() - started, 1)
            samples.append(row)
            print("t=%.0fs pss=%d kB" % (row["t_s"], row["total_pss_kb"]), flush=True)
        time.sleep(a.interval)
    summary = {
        "label": a.label,
        "package": a.package,
        "samples": len(samples),
        "peak_total_pss_kb": max((s["total_pss_kb"] for s in samples), default=0),
        "peak_java_heap_kb": max((s.get("java_heap_kb", 0) for s in samples), default=0),
        "peak_native_heap_kb": max((s.get("native_heap_kb", 0) for s in samples), default=0),
        "peak_graphics_kb": max((s.get("graphics_kb", 0) for s in samples), default=0),
        "series": samples,
    }
    pathlib.Path(a.out).parent.mkdir(parents=True, exist_ok=True)
    pathlib.Path(a.out).write_text(json.dumps(summary, indent=2), encoding="utf-8")
    print("wrote", a.out, "peak pss kB:", summary["peak_total_pss_kb"])
    return 0 if samples else 2


if __name__ == "__main__":
    sys.exit(main())
