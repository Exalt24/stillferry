"""Host side checks for keeping an album on the emulator, against the local Immich server.

    python tools/keep_e2e.py seed --name Trip --photos 500 [--videos 3] [--work build/keep]
                                                        make files and put them in a new album
    python tools/keep_e2e.py count Trip                 files of the album's folder now on the phone
    python tools/keep_e2e.py kill-at Trip N             kill the app's process once the folder holds N files
    python tools/keep_e2e.py verify Trip [--folder Trip] [--out docs/test-runs/keep-verify.json]
                                                        compare the SHA-1 of every file on the phone with the server's
    python tools/keep_e2e.py remove-from-album Trip N   take N items out of the album on the server
    python tools/keep_e2e.py add-to-album Trip N        put N new photos in it
    python tools/keep_e2e.py recent Now 6               make an album of N photos taken in the last weeks
    python tools/keep_e2e.py favourite Trip N           mark N items of an album as favourites
    python tools/keep_e2e.py person Lola Trip N         name a person and put their face on N items of an album
    python tools/keep_e2e.py verify "Last 3 months" --rule months:3
                                                        compare a rule's folder with the same server search
                                                        (rules: favourites, months:N, person:NAME)
    ... --anywhere                                      look in every kept folder, since a file that an
                                                        album and a rule both ask for is saved once

Standard library plus Pillow and ffmpeg for the files. Uses server/.api-key.
"""
import argparse
import base64
import datetime as dt
import hashlib
import json
import pathlib
import random
import subprocess
import sys
import time
import uuid

from e2e import ADB, PACKAGE, call, sha1_file

ROOT = pathlib.Path(__file__).resolve().parent.parent


def adb(*args):
    r = subprocess.run([ADB, *args], capture_output=True, timeout=900)
    return r.stdout.decode("utf-8", "replace")


def upload(path, when):
    boundary = uuid.uuid4().hex
    data = path.read_bytes()
    stamp = when.strftime("%Y-%m-%dT%H:%M:%S.000Z")
    head = "".join(
        '--%s\r\nContent-Disposition: form-data; name="%s"\r\n\r\n%s\r\n' % (boundary, k, v)
        for k, v in (("filename", path.name), ("fileCreatedAt", stamp), ("fileModifiedAt", stamp))
    )
    body = (head + '--%s\r\nContent-Disposition: form-data; name="assetData"; filename="%s"\r\n'
            "Content-Type: application/octet-stream\r\n\r\n" % (boundary, path.name)).encode()
    body += data + ("\r\n--%s--\r\n" % boundary).encode()
    status, resp = call("POST", "/assets", body, "multipart/form-data; boundary=" + boundary,
                        {"x-immich-checksum": sha1_file(path)})
    if status not in (200, 201):
        raise SystemExit("upload %s failed: %s %s" % (path.name, status, resp))
    return resp["id"]


def photo(folder, name, index, when):
    from PIL import Image, ImageDraw

    rng = random.Random(name)
    img = Image.new("RGB", (800, 600), tuple(rng.randrange(256) for _ in range(3)))
    draw = ImageDraw.Draw(img)
    for _ in range(8):
        x, y = rng.randrange(800), rng.randrange(600)
        draw.ellipse([x - 90, y - 90, x + 90, y + 90], fill=tuple(rng.randrange(256) for _ in range(3)))
    draw.text((20, 20), "%s %04d" % (name, index), fill=(255, 255, 255), font_size=48)
    exif = Image.Exif()
    stamp = when.strftime("%Y:%m:%d %H:%M:%S")
    exif[0x0132] = stamp
    exif.get_ifd(0x8769)[0x9003] = stamp
    path = folder / name
    img.save(path, "JPEG", quality=85, exif=exif)
    return path


def video(folder, name, seconds, bitrate, when):
    path = folder / name
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30",
         "-t", str(seconds), "-c:v", "libx264", "-preset", "ultrafast", "-b:v", bitrate, "-minrate", bitrate,
         "-maxrate", bitrate, "-bufsize", bitrate, "-x264-params", "nal-hrd=cbr", "-pix_fmt", "yuv420p",
         "-metadata", "creation_time=" + when.strftime("%Y-%m-%dT%H:%M:%SZ"), str(path)],
        check=True, timeout=600)
    return path


def album_named(name):
    status, albums = call("GET", "/albums")
    for a in albums:
        if a["albumName"] == name:
            return a["id"]
    raise SystemExit("no album " + name)


def search(filters):
    out, cursor = [], {"page": 1}
    while True:
        status, body = call("POST", "/search/metadata", dict(filters, size=1000, withExif=True, **cursor))
        out.extend(body["assets"]["items"])
        found = body["assets"]
        if found.get("nextCursor"):
            cursor = {"cursor": found["nextCursor"]}
        elif found.get("nextPage"):
            cursor = {"page": int(found["nextPage"])}
        else:
            return out


def assets(album_id):
    return search({"albumIds": [album_id]})


def rule_filter(rule):
    if rule == "favourites":
        return {"isFavorite": True}
    kind, _, value = rule.partition(":")
    if kind == "months":
        now = dt.datetime.now(dt.timezone.utc)
        month = now.month - 1 - int(value)
        year, month = now.year + month // 12, month % 12 + 1
        last = (dt.date(year + month // 12, month % 12 + 1, 1) - dt.timedelta(days=1)).day
        since = now.replace(year=year, month=month, day=min(now.day, last), hour=0, minute=0, second=0, microsecond=0)
        return {"takenAfter": since.strftime("%Y-%m-%dT%H:%M:%S.000Z")}
    if kind == "person":
        status, body = call("GET", "/people?size=500")
        for p in body["people"]:
            if p["name"] == value:
                return {"personIds": [p["id"]]}
    raise SystemExit("no rule " + rule)


def cmd_recent(a):
    work = ROOT / "build" / "keep" / a.name
    work.mkdir(parents=True, exist_ok=True)
    now = dt.datetime.now(dt.timezone.utc).replace(tzinfo=None, microsecond=0)
    ids = []
    for i in range(a.at):
        when = now - dt.timedelta(days=3 + 5 * i)
        ids.append(upload(photo(work, "%s_%04d.jpg" % (a.name, i), i, when), when))
    status, _ = call("POST", "/albums", {"albumName": a.name, "assetIds": ids})
    print("album", a.name, status, len(ids), "recent items")
    return 0


def cmd_favourite(a):
    ids = [i["id"] for i in sorted(assets(album_named(a.name)), key=lambda i: i["originalFileName"])][: a.at]
    status, _ = call("PUT", "/assets", {"ids": ids, "isFavorite": True})
    print("favourited", len(ids), "->", status)
    return 0


def cmd_person(a):
    status, person = call("POST", "/people", {"name": a.name})
    ids = [i["id"] for i in sorted(assets(album_named(a.album)), key=lambda i: i["originalFileName"])][-a.at:]
    done = 0
    for asset_id in ids:
        status, body = call("POST", "/faces", {"assetId": asset_id, "personId": person["id"], "x": 100, "y": 100,
                                               "width": 200, "height": 200, "imageWidth": 800, "imageHeight": 600})
        done += status in (200, 201)
    print("person", a.name, "on", done, "of", len(ids), "items", "" if done == len(ids) else body)
    return 0 if done == len(ids) else 1


def on_phone(folder):
    """{name: sha1} of the files in one kept folder, hashed on the phone."""
    out = adb("shell", "cd '/sdcard/Pictures/Stillferry/%s' 2>/dev/null && find . -maxdepth 1 -type f ! -name '.*' -exec sha1sum {} +" % folder)
    found = {}
    for line in out.splitlines():
        parts = line.strip().split("  ", 1)
        if len(parts) == 2:
            found[parts[1][2:]] = parts[0]
    return found


def anywhere():
    """[(folder/name, sha1)] of every file in every kept folder."""
    found = []
    for root in ("Pictures", "Movies"):  # Android 10 keeps videos under Movies
        out = adb("shell", "cd /sdcard/%s/Stillferry 2>/dev/null && find . -type f ! -name '.*' -exec sha1sum {} +" % root)
        found += [(line.split("  ", 1)[1][2:], line.split("  ", 1)[0]) for line in out.splitlines() if "  " in line.strip()]
    return found


def count(folder):
    out = adb("shell", "ls '/sdcard/Pictures/Stillferry/%s' 2>/dev/null" % folder)
    return len([n for n in out.splitlines() if n.strip()])


def cmd_seed(a):
    work = ROOT / a.work / a.name
    work.mkdir(parents=True, exist_ok=True)
    start = dt.datetime(2025, 1, 1, 8, 0, 0)
    ids = []
    for i in range(a.photos):
        when = start + dt.timedelta(minutes=97 * i)
        ids.append(upload(photo(work, "%s_%04d.jpg" % (a.name, i), i, when), when))
        if (i + 1) % 100 == 0:
            print("uploaded", i + 1, flush=True)
    lengths = [(3, "1500k"), (5, "2500k"), (int(a.big_mb * 8 / 16) or 1, "16000k"), (2, "1000k")]
    for i in range(a.videos):
        seconds, rate = lengths[i % len(lengths)]
        when = start + dt.timedelta(days=200 + i)
        ids.append(upload(video(work, "%s_clip_%d.mp4" % (a.name, i), seconds, rate, when), when))
    status, album = call("POST", "/albums", {"albumName": a.name, "assetIds": ids})
    print("album", a.name, status, len(ids), "items,", sum(p.stat().st_size for p in work.iterdir()), "bytes")
    return 0


def cmd_count(a):
    print(count(a.folder or a.name))
    return 0


def cmd_kill_at(a):
    started, seen = time.time(), 0
    while time.time() - started < a.timeout:
        seen = count(a.folder or a.name)
        if seen >= a.at:
            # A crash, not a force stop: Android keeps the job of a process that died.
            pid = adb("shell", "pidof", PACKAGE).strip()
            adb("shell", "run-as", PACKAGE, "kill", "-9", pid)
            print(json.dumps({"killed_when_phone_held": seen, "target": a.at, "pid": pid, "right_after": count(a.folder or a.name)}))
            return 0
        time.sleep(0.2)
    print("the folder never held", a.at, "last", seen)
    return 1


def cmd_verify(a):
    server = search(rule_filter(a.rule)) if a.rule else assets(album_named(a.name))
    want = {}
    for item in server:
        want[base64.b64decode(item["checksum"]).hex()] = item["originalFileName"]
    have = dict(anywhere()) if a.anywhere else on_phone(a.folder or a.name)
    by_sum = {}
    for name, digest in have.items():
        by_sum.setdefault(digest, []).append(name)
    result = {
        "album": a.name,
        "items_in_album": len(server),
        "videos_in_album": sum(1 for i in server if i["type"] == "VIDEO"),
        "bytes_in_album": sum((i.get("exifInfo") or {}).get("fileSizeInByte") or 0 for i in server),
        "files_on_phone": len(have),
        "missing_on_phone": sorted(want[c] for c in want if c not in by_sum),
        "unexpected_on_phone": [] if a.anywhere else sorted(n for c, names in by_sum.items() if c not in want for n in names),
        "duplicates_on_phone": sorted(n for names in by_sum.values() if len(names) > 1 for n in names),
    }
    result["all_checksums_match"] = not (result["missing_on_phone"] or result["unexpected_on_phone"] or result["duplicates_on_phone"])
    text = json.dumps(result, indent=2)
    print(text)
    if a.out:
        pathlib.Path(a.out).write_text(text + "\n", encoding="utf-8")
    return 0 if result["all_checksums_match"] else 1


def cmd_remove(a):
    album = album_named(a.name)
    ids = [i["id"] for i in sorted(assets(album), key=lambda i: i["originalFileName"])][: a.at]
    status, _ = call("DELETE", "/albums/%s/assets" % album, {"ids": ids})
    print("removed", len(ids), "from", a.name, "->", status)
    return 0


def cmd_add(a):
    album = album_named(a.name)
    work = ROOT / "build" / "keep" / a.name
    work.mkdir(parents=True, exist_ok=True)
    now = dt.datetime(2026, 6, 1, 12, 0, 0)
    stem = uuid.uuid4().hex[:6]
    ids = [upload(photo(work, "new_%s_%d.jpg" % (stem, i), i, now), now) for i in range(a.at)]
    status, _ = call("PUT", "/albums/%s/assets" % album, {"ids": ids})
    print("added", len(ids), "to", a.name, "->", status)
    return 0


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("seed")
    p.add_argument("--name", required=True)
    p.add_argument("--photos", type=int, default=500)
    p.add_argument("--videos", type=int, default=3)
    p.add_argument("--big-mb", type=float, default=80)
    p.add_argument("--work", default="build/keep")
    for command in ("count", "verify", "kill-at", "remove-from-album", "add-to-album", "recent", "favourite", "person"):
        p = sub.add_parser(command)
        p.add_argument("name")
        if command == "person":
            p.add_argument("album")
        if command in ("kill-at", "remove-from-album", "add-to-album", "recent", "favourite", "person"):
            p.add_argument("at", type=int)
        p.add_argument("--rule", default="")
        p.add_argument("--anywhere", action="store_true")
        p.add_argument("--folder", default="")
        p.add_argument("--out", default="")
        p.add_argument("--timeout", type=int, default=300)
    a = ap.parse_args()
    return {"seed": cmd_seed, "count": cmd_count, "kill-at": cmd_kill_at, "verify": cmd_verify,
            "remove-from-album": cmd_remove, "add-to-album": cmd_add, "recent": cmd_recent,
            "favourite": cmd_favourite, "person": cmd_person}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
