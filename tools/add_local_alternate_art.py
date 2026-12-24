#!/usr/bin/env python3
"""Adds the alternate arts found in local EN/ and FR/ folders to
_alternate_art.json, with their url on wololo.net:

  python3 add_local_alternate_art.py --json path/to/Sets/_alternate_art.json [--images .] [--dry-run]

Each <folder>/<card id>_<key>.jpg (key: an art name of ART_NAMES in
lowercase, other characters than letters and digits as "_") adds
  https://wololo.net/wc/images/alt_art/<folder>/<file name>
at the end of that art's urls for the folder's language (en/fr), creating
the card, the art or the language when needed. A url already there isn't
added twice; everything else of the file is kept.
"""
import argparse, glob, json, os, re

ART_NAMES = ["Promo Art", "Promo Art 2", "Band of Sirens", "MC4DB Promo", "Merlin Promo", "Corbintm", "Regalia Jungler", "Rose of Gondolin", "Rose of Gondolin 2", "M3t4lb0x"]
URL = "https://wololo.net/wc/images/alt_art/{folder}/{filename}"
FOLDERS = {"EN": "en", "FR": "fr"}


def art_key(name):
    return re.sub(r"[^a-z0-9]", "_", name.lower())


def split_name(stem):
    """'01001a_promo_art_2' -> ('01001a', 'Promo Art 2'), or None"""
    for name in sorted(ART_NAMES, key=lambda n: -len(art_key(n))):  # longest key first
        suffix = "_" + art_key(name)
        if stem.endswith(suffix) and len(stem) > len(suffix):
            return stem[:-len(suffix)], name
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", required=True)
    ap.add_argument("--images", default=".")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    text = open(args.json, encoding="utf-8").read() if os.path.exists(args.json) else "{}"
    data = json.loads(re.sub(r",(\s*[}\]])", r"\1", text))
    added, present, unknown = 0, 0, []
    for folder, lang in FOLDERS.items():
        for path in sorted(glob.glob(os.path.join(args.images, folder, "*.jpg"))):
            filename = os.path.basename(path)
            parts = split_name(filename[:-len(".jpg")])
            if not parts:
                unknown.append(os.path.join(folder, filename))
                continue
            card_id, art_name = parts
            url = URL.format(folder=folder, filename=filename)
            urls = data.setdefault(card_id, {}).setdefault(art_name, {}).setdefault("urls", {}).setdefault(lang, [])
            if url in urls:
                present += 1
                continue
            urls.append(url)
            added += 1
            print("+ %s %s (%s)" % (card_id, art_name, lang))
    print("\n%d urls added, %d already there" % (added, present))
    if unknown:
        print("%d files not matching an art name of ART_NAMES:" % len(unknown))
        for f in unknown:
            print("  " + f)
    if not args.dry_run:
        with open(args.json, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(data, indent="\t", ensure_ascii=False) + "\n")
        print("written: " + args.json)


if __name__ == "__main__":
    main()
