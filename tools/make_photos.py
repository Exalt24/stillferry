"""Generate synthetic sample photos with EXIF capture dates.

Every picture is a seeded gradient with a few soft shapes and light noise, so nothing here is a real
person's photo. Each file is unique (its seed is derived from the run seed and its index), carries an
EXIF DateTimeOriginal spread over the last N days, and has its modified time set to the same moment so
MediaStore and the file system agree.

    python tools/make_photos.py --count 2200 --out build/photos [--seed 7] [--days 90] [--size 1600x1200]
"""
import argparse
import datetime as dt
import os
import pathlib
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


def make_one(index: int, seed: int, size, when: dt.datetime) -> Image.Image:
    rng = random.Random(seed * 100003 + index)
    nrng = np.random.default_rng(seed * 100003 + index)
    w, h = size
    c1 = np.array([rng.randrange(256) for _ in range(3)], dtype=np.float32)
    c2 = np.array([rng.randrange(256) for _ in range(3)], dtype=np.float32)
    ramp = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :, None]
    tilt = np.linspace(0.0, rng.uniform(0.0, 0.6), h, dtype=np.float32)[:, None, None]
    mix = np.clip(ramp + tilt, 0.0, 1.0)
    base = c1[None, None, :] * (1.0 - mix) + c2[None, None, :] * mix
    base += nrng.normal(0.0, 6.0, size=(h, w, 1)).astype(np.float32)
    img = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB")
    layer = Image.new("RGB", (w, h), (0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(rng.randrange(3, 7)):
        r = rng.randrange(h // 10, h // 3)
        x, y = rng.randrange(0, w), rng.randrange(0, h)
        col = tuple(rng.randrange(40, 256) for _ in range(3))
        d.ellipse([x - r, y - r, x + r, y + r], fill=col)
    layer = layer.filter(ImageFilter.GaussianBlur(h // 25))
    img = Image.blend(img, layer, 0.35)
    ImageDraw.Draw(img).text((24, 20), "%04d  %s" % (index, when.strftime("%Y-%m-%d")), fill=(255, 255, 255))
    return img


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=2200)
    ap.add_argument("--out", required=True)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--days", type=int, default=90)
    ap.add_argument("--size", default="1600x1200")
    ap.add_argument("--end", default="2026-12-05", help="last capture day, so a rerun produces the same dates")
    ap.add_argument("--prefix", default="IMG")
    ap.add_argument("--start-index", type=int, default=0)
    a = ap.parse_args()
    size = tuple(int(x) for x in a.size.split("x"))
    out = pathlib.Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    end = dt.datetime.fromisoformat(a.end + "T23:00:00")
    rng = random.Random(a.seed)
    for n in range(a.count):
        index = a.start_index + n
        day = end.date() - dt.timedelta(days=rng.randrange(a.days))
        when = dt.datetime.combine(day, dt.time(rng.randrange(7, 23), rng.randrange(60), rng.randrange(60)))
        img = make_one(index, a.seed, size, when)
        exif = Image.Exif()
        stamp = when.strftime("%Y:%m:%d %H:%M:%S")
        exif[0x0132] = stamp
        exif[0x010F] = "Stillferry sample"
        exif[0x0110] = "Synthetic %d" % (index % 7)
        exif.get_ifd(0x8769)[0x9003] = stamp
        exif.get_ifd(0x8769)[0x9004] = stamp
        name = "%s_%s_%04d.jpg" % (a.prefix, when.strftime("%Y%m%d_%H%M%S"), index)
        path = out / name
        img.save(path, "JPEG", quality=82, exif=exif)
        ts = when.timestamp()
        os.utime(path, (ts, ts))
    print("wrote %d photos to %s" % (a.count, out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
