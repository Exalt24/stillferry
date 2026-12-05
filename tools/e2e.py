"""Host side checks for the end to end run on the emulator against a real Immich server.

    python tools/e2e.py server-count                       assets the server holds now
    python tools/e2e.py reset-server                       delete every asset on the server (force) so a run starts from zero
    python tools/e2e.py kill-at N [--out docs/test-runs/kill.json] [--snapshot-out docs/test-runs/queue-after-kill.json]
                                                           poll the server, and force-stop the app the moment it holds N assets (a kill in the middle of an upload run)
    python tools/e2e.py seed-remote <folder>               upload the photos in <folder> straight through the API (server only photos)
    python tools/e2e.py snapshot-db --out docs/test-runs/queue-after-kill.json
                                                           copy the app's SQLite file off a debug build and summarise the upload queue
    python tools/e2e.py verify --device <folder> --keep N --remote-only <folder> --out docs/test-runs/e2e-verify.json
                                                           compare the server's assets with the checksums of the photos that should be there

The device photos are the first N files (sorted by name) of the folder the sample photos were generated
into, the same files that sit on the emulator. Standard library only.
"""
import argparse
import base64
import hashlib
import json
import pathlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent
KEY_FILE = ROOT / "server" / ".api-key"
BASE = "http://localhost:2283/api"
ADB = "C:/Android/sdk/platform-tools/adb.exe"
PACKAGE = "dev.exalt24.stillferry"
STATUS = {0: "pending", 1: "inFlight", 2: "retryWait", 3: "done", 4: "failed"}


def key():
    return KEY_FILE.read_text(encoding="utf-8").strip()


def call(method, path, body=None, content_type="application/json", extra=None):
    headers = {"x-api-key": key(), "Accept": "application/json", "Content-Type": content_type}
    headers.update(extra or {})
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            raw = r.read()
            return r.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, json.loads(raw) if raw else None


def server_assets():
    out, page = [], 1
    while True:
        status, body = call("POST", "/search/metadata", {"page": page, "size": 1000, "withExif": False})
        if status not in (200, 201):
            raise SystemExit("search failed %s %s" % (status, body))
        assets = body["assets"]
        out.extend(assets["items"])
        if not assets.get("nextPage"):
            return out
        page = int(assets["nextPage"])


def b64_to_hex(b64):
    return base64.b64decode(b64).hex()


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def cmd_server_count(_):
    status, body = call("GET", "/assets/statistics")
    print(json.dumps(body))
    return 0


def cmd_reset_server(_):
    ids = [i["id"] for i in server_assets()]
    if ids:
        status, body = call("DELETE", "/assets", {"ids": ids, "force": True})
        print("delete", len(ids), "assets ->", status)
    # Immich deletes through a queue: wait until the count reads zero and stays there, or a seed that
    # follows can be removed by the delete job that is still running.
    quiet = 0
    for _ in range(60):
        status, body = call("GET", "/assets/statistics")
        quiet = quiet + 1 if body and body.get("total") == 0 else 0
        if quiet >= 5:
            break
        time.sleep(0.5)
    print(json.dumps(body))
    return 0 if body and body.get("total") == 0 else 1


def cmd_kill_at(a):
    started = time.time()
    seen = 0
    while time.time() - started < a.timeout:
        status, body = call("GET", "/assets/statistics")
        seen = (body or {}).get("total", 0)
        if seen >= a.at:
            stop = adb("shell", "am", "force-stop", PACKAGE)
            if stop.returncode != 0:
                print("force-stop failed (with two devices attached set ANDROID_SERIAL):", stop.stderr.decode(errors="replace").strip())
                return 2
            if a.snapshot_out:
                # WorkManager restarts the process within a fraction of a second, so copy the queue first.
                snapshot_db(a.snapshot_out)
            result = {"killed_when_server_held": seen, "target": a.at, "seconds_after_start": round(time.time() - started, 1)}
            print(json.dumps(result))
            if a.out:
                pathlib.Path(a.out).write_text(json.dumps(result, indent=2), encoding="utf-8")
            return 0
        time.sleep(0.2)
    print("the server never reached", a.at, "(last seen %d)" % seen)
    return 1


def cmd_seed_remote(a):
    n = 0
    for f in sorted(pathlib.Path(a.folder).glob("*.jpg")):
        boundary = uuid.uuid4().hex
        stamp = "2026-11-%02dT10:00:00.000Z" % (1 + n)
        data = f.read_bytes()
        head = "".join(
            '--%s\r\nContent-Disposition: form-data; name="%s"\r\n\r\n%s\r\n' % (boundary, k, v)
            for k, v in (("filename", f.name), ("fileCreatedAt", stamp), ("fileModifiedAt", stamp))
        )
        body = (head + '--%s\r\nContent-Disposition: form-data; name="assetData"; filename="%s"\r\nContent-Type: image/jpeg\r\n\r\n' % (boundary, f.name)).encode()
        body += data + ("\r\n--%s--\r\n" % boundary).encode()
        status, resp = call("POST", "/assets", body, "multipart/form-data; boundary=" + boundary, {"x-immich-checksum": sha1_file(f)})
        print(f.name, status, resp)
        n += 1
    return 0


def adb(*args):
    return subprocess.run([ADB, *args], capture_output=True, timeout=120)


def cmd_snapshot_db(a):
    return snapshot_db(a.out)


def snapshot_db(out_path):
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="stillferry_db_"))
    try:
        for name in ("stillferry.db", "stillferry.db-wal", "stillferry.db-shm"):
            r = adb("exec-out", "run-as", PACKAGE, "cat", "databases/" + name)
            if r.returncode == 0 and r.stdout:
                (tmp / name).write_bytes(r.stdout)
        if not (tmp / "stillferry.db").exists():
            print("could not read the app database (needs a debug build)")
            return 1
        con = sqlite3.connect(str(tmp / "stillferry.db"))
        rows = con.execute("SELECT status, COUNT(*), SUM(attempts), SUM(duplicate) FROM uploads GROUP BY status").fetchall()
        summary = {STATUS[s]: {"count": n, "attempts_total": att, "found_on_server_already": dup} for s, n, att, dup in rows}
        local = con.execute("SELECT COUNT(*), SUM(checksum IS NOT NULL) FROM local_assets").fetchone()
        remote = con.execute("SELECT COUNT(*) FROM remote_assets").fetchone()[0]
        out = {"queue": summary, "local_assets": local[0], "local_hashed": local[1], "remote_assets_known": remote}
        con.close()
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    text = json.dumps(out, indent=2)
    print(text)
    if out_path:
        pathlib.Path(out_path).write_text(text, encoding="utf-8")
    return 0


def cmd_verify(a):
    device = sorted(pathlib.Path(a.device).glob("*.jpg"))[: a.keep]
    remote_only = sorted(pathlib.Path(a.remote_only).glob("*.jpg")) if a.remote_only else []
    expected = {sha1_file(f): f.name for f in list(device) + list(remote_only)}
    items = server_assets()
    on_server = {b64_to_hex(i["checksum"]): i for i in items}
    missing = sorted(expected[c] for c in expected if c not in on_server)
    unexpected = sorted(on_server[c]["originalFileName"] for c in on_server if c not in expected)
    name_mismatch = sorted(
        expected[c] for c in expected if c in on_server and on_server[c]["originalFileName"] != expected[c]
    )
    result = {
        "expected_assets": len(expected),
        "device_photos_expected": len(device),
        "server_only_photos_expected": len(remote_only),
        "server_assets": len(items),
        "server_distinct_checksums": len(on_server),
        "missing_on_server": missing,
        "unexpected_on_server": unexpected,
        "file_name_differs": name_mismatch,
        "all_checksums_match": not missing and not unexpected and len(items) == len(expected) and len(on_server) == len(items),
    }
    text = json.dumps(result, indent=2)
    print(text)
    if a.out:
        pathlib.Path(a.out).write_text(text, encoding="utf-8")
    return 0 if result["all_checksums_match"] else 1


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("server-count")
    sub.add_parser("reset-server")
    p = sub.add_parser("kill-at")
    p.add_argument("at", type=int)
    p.add_argument("--timeout", type=int, default=300)
    p.add_argument("--out", default="")
    p.add_argument("--snapshot-out", default="", help="copy the app's queue to this file right after the kill")
    p = sub.add_parser("seed-remote")
    p.add_argument("folder")
    p = sub.add_parser("snapshot-db")
    p.add_argument("--out", default="")
    p = sub.add_parser("verify")
    p.add_argument("--device", required=True)
    p.add_argument("--keep", type=int, required=True)
    p.add_argument("--remote-only", default="")
    p.add_argument("--out", default="")
    a = ap.parse_args()
    return {"server-count": cmd_server_count, "reset-server": cmd_reset_server, "kill-at": cmd_kill_at, "seed-remote": cmd_seed_remote, "snapshot-db": cmd_snapshot_db, "verify": cmd_verify}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
