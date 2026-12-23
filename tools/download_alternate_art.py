#!/usr/bin/env python3
"""Downloads every image of _alternate_art.json, as JPEG:
  EN/<card id>_<art key>.jpg, FR/<card id>_<art key>.jpg ...
(one folder per language of "urls", art key: the art name in lowercase,
other characters than letters and digits replaced by "_", as in the game).

  pip install pillow
  python3 download_alternate_art.py --json path/to/Sets/_alternate_art.json [--out .] [--delay 1.5]

Images already downloaded are skipped. One download at a time, --delay
seconds apart. For several urls in a language, the first that works is kept.
"""
import argparse, io, json, os, re, sys, time, urllib.request
from PIL import Image

HEADERS = {"User-Agent": "WarnelChawpiovs alternate art download (one request at a time)"}


def art_key(name):
    return re.sub(r"[^a-z0-9]", "_", name.lower())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", required=True)
    ap.add_argument("--out", default=".")
    ap.add_argument("--delay", type=float, default=1.5)
    ap.add_argument("--quality", type=int, default=92)
    args = ap.parse_args()
    text = open(args.json, encoding="utf-8").read()
    data = json.loads(re.sub(r",(\s*[}\]])", r"\1", text))
    ok, skipped, failed = 0, 0, []
    for card_id, arts in data.items():
        for art_name, art in arts.items():
            for lang, urls in art.get("urls", {}).items():
                folder = os.path.join(args.out, lang.upper())
                os.makedirs(folder, exist_ok=True)
                dest = os.path.join(folder, "%s_%s.jpg" % (card_id, art_key(art_name)))
                if os.path.exists(dest):
                    skipped += 1
                    continue
                for url in urls:
                    time.sleep(args.delay)
                    try:
                        req = urllib.request.Request(url, headers=HEADERS)
                        with urllib.request.urlopen(req, timeout=60) as r:
                            raw = r.read()
                        img = Image.open(io.BytesIO(raw))
                        if img.mode in ("RGBA", "LA", "P"):
                            img = img.convert("RGBA")
                            background = Image.new("RGB", img.size, (255, 255, 255))
                            background.paste(img, mask=img.split()[-1])
                            img = background
                        img.convert("RGB").save(dest, "JPEG", quality=args.quality)
                        ok += 1
                        print("ok   %s" % dest)
                        break
                    except Exception as e:
                        print("fail %s (%s)" % (url, e), file=sys.stderr)
                else:
                    failed.append(dest)
    print("\n%d downloaded, %d already there, %d failed" % (ok, skipped, len(failed)))
    for f in failed:
        print("  " + f)


if __name__ == "__main__":
    main()
