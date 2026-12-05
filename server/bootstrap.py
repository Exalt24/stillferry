"""Create the admin user and an API key on a fresh local Immich server.

Standard library only. Run once after `docker compose up -d immich-server redis database`:

    python server/bootstrap.py [--base http://localhost:2283]

It writes the key to server/.api-key (git-ignored) and prints the server version.
The admin account is a throwaway on a test server that holds generated photos only.
"""
import argparse
import json
import pathlib
import sys
import time
import urllib.error
import urllib.request

EMAIL = "admin@stillferry.test"
PASSWORD = "stillferry-local-test-only"
KEY_FILE = pathlib.Path(__file__).with_name(".api-key")


def call(base, method, path, body=None, token=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + "/api" + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    req.add_header("Accept", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return r.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        raw = e.read()
        return e.code, json.loads(raw) if raw else None


def wait_until_up(base, seconds=180):
    """The container reports healthy a little after it starts: poll the ping endpoint until it answers."""
    deadline = time.time() + seconds
    while time.time() < deadline:
        try:
            status, _ = call(base, "GET", "/server/ping")
            if status == 200:
                return True
        except (urllib.error.URLError, OSError):
            pass
        print("waiting for the server", flush=True)
        time.sleep(3)
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://localhost:2283")
    a = ap.parse_args()
    if not wait_until_up(a.base):
        print("the server did not answer in time")
        return 1
    status, ver = call(a.base, "GET", "/server/version")
    print("server version", ver)
    status, body = call(a.base, "POST", "/auth/admin-sign-up", {"email": EMAIL, "name": "Stillferry Admin", "password": PASSWORD})
    print("admin sign-up", status)
    if status not in (201, 200, 400):
        print(body)
        return 1
    status, body = call(a.base, "POST", "/auth/login", {"email": EMAIL, "password": PASSWORD})
    if status not in (200, 201):
        print("login failed", status, body)
        return 1
    token = body["accessToken"]
    status, body = call(a.base, "POST", "/api-keys", {"name": "stillferry-app", "permissions": ["all"]}, token)
    if status not in (200, 201):
        print("api key failed", status, body)
        return 1
    KEY_FILE.write_text(body["secret"], encoding="utf-8")
    print("api key written to", KEY_FILE.name, "(length %d)" % len(body["secret"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
