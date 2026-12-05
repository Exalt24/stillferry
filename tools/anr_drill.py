"""Capture the evidence for the main thread block described in docs/anr-drill.md.

    python tools/anr_drill.py --label blocked --out docs/test-runs/anr [--serial emulator-5556] [--seconds 25]

Install the build under test first (`flutter build apk --debug --dart-define=MEDIA_THREAD=main` for the
blocked build, a plain debug build for the fixed one). The script force-stops the app, clears logcat and
the frame statistics, starts a Perfetto trace on the device (Android system trace with the app's own
slices), launches the app, taps the screen every second so input events are queued behind the block,
then writes into <out>/<label>-*:
  logcat.txt       the app's log lines, StrictMode reports, Choreographer skipped frame lines, ANR lines
  gfxinfo.txt      dumpsys gfxinfo (total frames and janky frames since launch)
  trace.pftrace    the Perfetto trace, open it at ui.perfetto.dev or read it with tools/trace_slices.py
Standard library only.
"""
import argparse
import pathlib
import subprocess
import sys
import time

DEFAULT_ADB = "C:/Android/sdk/platform-tools/adb.exe"
PACKAGE = "dev.exalt24.stillferry"
CONFIG = """
buffers { size_kb: 65536 fill_policy: DISCARD }
data_sources {
  config {
    name: "linux.ftrace"
    ftrace_config {
      ftrace_events: "sched/sched_switch"
      atrace_categories: "view"
      atrace_categories: "gfx"
      atrace_categories: "input"
      atrace_categories: "am"
      atrace_apps: "dev.exalt24.stillferry"
    }
  }
}
duration_ms: %d
"""


def adb(adb_path, serial, *args, stdin=None, timeout=120):
    cmd = [adb_path] + (["-s", serial] if serial else []) + list(args)
    r = subprocess.run(cmd, input=stdin, capture_output=True, timeout=timeout)
    return r.stdout.decode("utf-8", "replace")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--label", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--serial", default="")
    ap.add_argument("--adb", default=DEFAULT_ADB)
    ap.add_argument("--seconds", type=int, default=25)
    a = ap.parse_args()
    out = pathlib.Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    A, S = a.adb, a.serial
    adb(A, S, "shell", "am", "force-stop", PACKAGE)
    adb(A, S, "logcat", "-c")
    adb(A, S, "shell", "dumpsys", "gfxinfo", PACKAGE, "reset")
    remote = "/data/misc/perfetto-traces/stillferry-%s.pftrace" % a.label
    adb(A, S, "shell", "rm", "-f", remote)
    cfg = (CONFIG % ((a.seconds + 4) * 1000)).encode()
    tracer = subprocess.Popen(
        [A] + (["-s", S] if S else []) + ["shell", "perfetto", "-c", "-", "--txt", "-o", remote],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    tracer.stdin.write(cfg)
    tracer.stdin.close()
    time.sleep(2)
    adb(A, S, "shell", "monkey", "-p", PACKAGE, "-c", "android.intent.category.LAUNCHER", "1")
    started = time.time()
    while time.time() - started < a.seconds:
        adb(A, S, "shell", "input", "tap", "540", "1200")
        time.sleep(1)
    tracer.wait(timeout=60)
    log = adb(A, S, "logcat", "-d", "-v", "threadtime")
    keep = ("StillferryMedia", "StrictMode", "Choreographer", "ANR in", "Skipped", "Davey", "am_anr", "InputDispatcher")
    lines = [ln for ln in log.splitlines() if any(k in ln for k in keep)]
    (out / ("%s-logcat.txt" % a.label)).write_text("\n".join(lines) + "\n", encoding="utf-8")
    (out / ("%s-gfxinfo.txt" % a.label)).write_text(adb(A, S, "shell", "dumpsys", "gfxinfo", PACKAGE), encoding="utf-8")
    pulled = subprocess.run([A] + (["-s", S] if S else []) + ["pull", remote, str(out / ("%s-trace.pftrace" % a.label))], capture_output=True, text=True, timeout=120)
    print(pulled.stdout.strip() or pulled.stderr.strip())
    print("wrote %s-*.txt and the trace into %s" % (a.label, out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
