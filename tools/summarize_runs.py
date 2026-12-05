"""Collapse the repeated scroll runs in docs/test-runs/ into one summary file (medians and ranges).

    python tools/summarize_runs.py [--dir docs/test-runs]

Reads scroll-perf-<mode>-run<N>.json and meminfo-<mode>-run<N>.json for the modes naive and bounded and
writes scroll-summary.json: for each metric the value of every run, and the median.
"""
import argparse
import json
import pathlib
import statistics
import sys

SCROLL_KEYS = ("janky_frame_percent", "janky_build_percent", "janky_raster_percent", "build_ms_p50", "build_ms_p95", "raster_ms_p50", "raster_ms_p95", "total_span_ms_p95", "tiles_with_picture_percent_mean")
MEM_KEYS = ("peak_total_pss_kb", "peak_native_heap_kb", "peak_java_heap_kb")


def runs(folder, prefix, mode):
    return sorted(folder.glob("%s-%s-run*.json" % (prefix, mode)))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default="docs/test-runs")
    a = ap.parse_args()
    folder = pathlib.Path(a.dir)
    out = {}
    for mode in ("naive", "bounded"):
        scroll = [json.loads(p.read_text(encoding="utf-8")) for p in runs(folder, "scroll-perf", mode)]
        mem = [json.loads(p.read_text(encoding="utf-8")) for p in runs(folder, "meminfo", mode)]
        if not scroll or not mem:
            print("no runs for", mode)
            return 2
        row = {"runs": len(scroll)}
        for key in SCROLL_KEYS:
            values = [r[key] for r in scroll if key in r]
            if values:
                row[key] = {"values": values, "median": round(statistics.median(values), 2)}
        for key in MEM_KEYS:
            values = [r[key] for r in mem]
            row[key] = {"values": values, "median": statistics.median(values), "median_mb": round(statistics.median(values) / 1024, 1)}
        out[mode] = row
    n, b = out["naive"], out["bounded"]
    out["peak_pss_change_percent"] = round(100.0 * (b["peak_total_pss_kb"]["median"] - n["peak_total_pss_kb"]["median"]) / n["peak_total_pss_kb"]["median"], 1)
    out["native_heap_change_percent"] = round(100.0 * (b["peak_native_heap_kb"]["median"] - n["peak_native_heap_kb"]["median"]) / n["peak_native_heap_kb"]["median"], 1)
    text = json.dumps(out, indent=2)
    (folder / "scroll-summary.json").write_text(text, encoding="utf-8")
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
