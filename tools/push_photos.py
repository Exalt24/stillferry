"""Push the generated sample photos to the emulator and make MediaStore index them.

    python tools/push_photos.py <photo folder> [--dir /sdcard/DCIM/Stillferry] [--adb PATH] [--serial emulator-5554]

Pushes the whole folder in one adb call, asks MediaProvider to scan the volume, then prints how many
images MediaStore lists under the folder, once per poll, until all of them are listed.
"""
import argparse
import pathlib
import subprocess
import sys
import time

DEFAULT_ADB = "C:/Android/sdk/platform-tools/adb.exe"


def adb(adb_path, serial, *args, check=True):
    cmd = [adb_path] + (["-s", serial] if serial else []) + list(args)
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=900)
    except subprocess.TimeoutExpired:
        raise SystemExit("adb %s timed out after 900 s" % " ".join(args))
    if check and r.returncode != 0:
        raise SystemExit("adb %s failed: %s" % (" ".join(args), r.stderr.strip() or r.stdout.strip()))
    return r.stdout


def listed(adb_path, serial, folder):
    out = adb(adb_path, serial, "shell", "content", "query", "--uri", "content://media/external/images/media",
              "--projection", "_id", "--where", "\"_data LIKE '%%%s/%%'\"" % folder.replace("/sdcard", "", 1), check=False)
    return sum(1 for line in out.splitlines() if line.startswith("Row:"))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("--dir", default="/sdcard/DCIM/Stillferry")
    ap.add_argument("--adb", default=DEFAULT_ADB)
    ap.add_argument("--serial", default="")
    ap.add_argument("--polls", type=int, default=60)
    a = ap.parse_args()
    src = pathlib.Path(a.folder)
    files = sorted(src.glob("*.jpg"))
    if not files:
        print("no jpg files in", src)
        return 1
    adb(a.adb, a.serial, "shell", "mkdir", "-p", a.dir)
    started = time.time()
    adb(a.adb, a.serial, "push", str(src) + "/.", a.dir + "/")
    print("pushed %d files in %.0f s" % (len(files), time.time() - started))
    adb(a.adb, a.serial, "shell", "content", "call", "--uri", "content://media/", "--method", "scan_volume", "--arg", "external_primary", check=False)
    for _ in range(a.polls):
        n = listed(a.adb, a.serial, a.dir)
        print("MediaStore lists %d of %d images under %s" % (n, len(files), a.dir), flush=True)
        if n >= len(files):
            return 0
        time.sleep(5)
    return 2


if __name__ == "__main__":
    sys.exit(main())
