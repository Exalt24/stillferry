"""Summarise a Perfetto trace of the app: the app's own slices and the frames the main thread missed.

    pip install perfetto
    python tools/trace_slices.py docs/test-runs/anr/blocked-trace.pftrace [--out docs/test-runs/anr/blocked-trace-summary.json]

The app process is found through the `stillferry.media.page` slice the plugin writes with android.os.Trace
(a trace started before the process does not always carry the process name). The script prints the
longest slices of that process with the thread each ran on, every `stillferry.media.page` slice with a
flag for the main thread, and how many Choreographer#doFrame slices on the main thread ran longer than one
60 Hz frame.
"""
import argparse
import json
import pathlib
import sys

from perfetto.trace_processor import TraceProcessor

FRAME_MS = 1000.0 / 60.0

APP = """
SELECT t.upid AS upid
FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread t USING (utid)
WHERE s.name = 'stillferry.media.page'
LIMIT 1
"""

LONGEST = """
SELECT s.name AS name, s.dur / 1e6 AS ms, t.name AS thread, (t.tid = p.pid) AS on_main_thread
FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread t USING (utid)
JOIN process p USING (upid)
WHERE t.upid = {upid} AND s.name NOT LIKE 'Choreographer%'
ORDER BY s.dur DESC
LIMIT 8
"""

PAGES = """
SELECT s.dur / 1e6 AS ms, t.name AS thread, (t.tid = p.pid) AS on_main_thread
FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread t USING (utid)
JOIN process p USING (upid)
WHERE t.upid = {upid} AND s.name = 'stillferry.media.page'
ORDER BY s.ts
"""

FRAMES = """
SELECT COUNT(*) AS frames,
       SUM(CASE WHEN s.dur / 1e6 > {frame_ms} THEN 1 ELSE 0 END) AS over_budget,
       MAX(s.dur) / 1e6 AS longest_ms
FROM slice s
JOIN thread_track tt ON s.track_id = tt.id
JOIN thread t USING (utid)
JOIN process p USING (upid)
WHERE t.upid = {upid} AND t.tid = p.pid AND s.name LIKE 'Choreographer#doFrame%'
"""


def rows(tp, sql):
    return [{k: (round(v, 2) if isinstance(v, float) else v) for k, v in r.__dict__.items()} for r in tp.query(sql)]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("trace")
    ap.add_argument("--out", default="")
    a = ap.parse_args()
    tp = TraceProcessor(file_path=a.trace)
    try:
        found = rows(tp, APP)
        if not found:
            print("no stillferry.media.page slice in the trace: the app did not list photos while it was recorded")
            return 2
        upid = int(found[0]["upid"])
        result = {
            "trace": pathlib.Path(a.trace).name,
            "longest_slices": rows(tp, LONGEST.format(upid=upid)),
            "media_page_slices": rows(tp, PAGES.format(upid=upid)),
            "main_thread_frames": rows(tp, FRAMES.format(upid=upid, frame_ms=FRAME_MS))[0],
        }
    finally:
        tp.close()
    text = json.dumps(result, indent=2)
    print(text)
    if a.out:
        pathlib.Path(a.out).write_text(text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
