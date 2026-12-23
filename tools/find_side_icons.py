#!/usr/bin/env python3
"""Finds the stat icons (THW/ATK/DEF badges, REC for alter-egos) printed on
alternate art images, and writes the matching "_side_icons_meta" in
_alternate_art.json, so the game's side icons (SideIcons.gd) are drawn over
them.

  pip install pillow
  python3 find_side_icons.py --json path/to/Sets/_alternate_art.json --images . [--debug debug] [--dry-run]

--images: the folder holding EN/ and FR/ (from download_alternate_art.py).
--debug: writes each image with the badges found boxed, to check them.

How: the badges are the strongly coloured blobs of the left strip of the
card (blue thwart, red attack, green defense, yellow/orange recover), each
with a white number inside. Their centers give the icons' positions, the
distance between two badges gives the scale. Positions are in the units of
SideIcons.gd (a 200x280 card), and the heart goes below the last badge, at
the same distance as in icons_by_type_code.
"""
import argparse, json, os, re, sys
from collections import deque
from PIL import Image, ImageDraw, ImageFilter

CARD = (200.0, 280.0)             # CFConst.CARD_SIZE
ICON = 38.0                       # SideIcons texture size
DEFAULT_SPACING = 40.5            # icons_by_type_code: thwart 34 -> attack 74.5
BADGE = (31.9, 22.9)              # a badge's size (card units) for scale 1, measured on hero promos
HEART_GAP = {"hero": 155 - 114.5, "alter_ego": 145 - 34}   # heart below the last icon

# adjustments, from the values tuned by hand in the game (MC4DB Promo
# Spider-Man): icons a bit larger than the printed badges (to cover them
# fully), a bit higher, and the heart a bit lower
SCALE_FACTOR = 1.015
Y_OFFSET = -0.4
HEART_GAP_FACTOR = 1.075

# (hue, saturation, value) ranges, 0-255 (Pillow's HSV)
COLORS = {
    "thwart":  [((135, 110, 70), (186, 255, 255))],
    "attack":  [((0, 120, 70), (11, 255, 255)), ((239, 120, 70), (255, 255, 255))],
    "defense": [((57, 90, 60), (121, 255, 255))],
    "recover": [((20, 120, 120), (48, 255, 255))],
}
ORDER = {"hero": ["thwart", "attack", "defense"], "alter_ego": ["recover"]}


WORK_WIDTH = 300   # images are analyzed at this width (fast, same results)


def _mask(hsv_pixels, w, h, ranges, box):
    """an "L" image: 255 where the pixel's color is in one of the ranges, inside box"""
    x0, y0, x1, y1 = box
    mask = Image.new("L", (w, h), 0)
    m = mask.load()
    for y in range(y0, y1):
        for x in range(x0, x1):
            hh, ss, vv = hsv_pixels[x, y]
            for lo, hi in ranges:
                if lo[0] <= hh <= hi[0] and lo[1] <= ss <= hi[1] and lo[2] <= vv <= hi[2]:
                    m[x, y] = 255
                    break
    return mask


def _components(mask, box):
    """bounding boxes and areas of the 8-connected blobs of a mask"""
    m = mask.load()
    x0, y0, x1, y1 = box
    seen = set()
    result = []
    for y in range(y0, y1):
        for x in range(x0, x1):
            if m[x, y] and (x, y) not in seen:
                seen.add((x, y))
                queue = deque([(x, y)])
                bx0, by0, bx1, by1, area = x, y, x, y, 0
                while queue:
                    cx, cy = queue.popleft()
                    area += 1
                    bx0, by0, bx1, by1 = min(bx0, cx), min(by0, cy), max(bx1, cx), max(by1, cy)
                    for dx in (-1, 0, 1):
                        for dy in (-1, 0, 1):
                            nx, ny = cx + dx, cy + dy
                            if x0 <= nx < x1 and y0 <= ny < y1 and m[nx, ny] and (nx, ny) not in seen:
                                seen.add((nx, ny))
                                queue.append((nx, ny))
                result.append((bx0, by0, bx1 - bx0 + 1, by1 - by0 + 1, area))
    return result


def badge(hsv, name, w, h):
    """the badge of a color: (cx, cy, bw, bh) in pixels, or None"""
    # the left strip only, below the hand/hp boxes, above the text box
    box = (0, int(h * 0.12), int(w * 0.22), int(h * 0.75))
    px = hsv.load()
    mask = _mask(px, w, h, COLORS[name], box)
    mask = mask.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MinFilter(5))  # closing
    white = _mask(px, w, h, [((0, 0, 200), (255, 60, 255))], box).load()
    best, best_score = None, 0
    for x, y, bw, bh, area in _components(mask, box):
        if bw < w * 0.05 or bh < h * 0.03 or bw > w * 0.2 or bh > h * 0.12:
            continue
        if not 0.5 < bw / float(bh) < 2.0:
            continue
        # the number: white pixels inside the badge's box
        whites = sum(1 for yy in range(y, y + bh) for xx in range(x, x + bw) if white[xx, yy])
        white_ratio = whites / float(bw * bh)
        if white_ratio < 0.04:
            continue
        score = area * (1 + white_ratio)
        if score > best_score:
            best, best_score = (x + bw / 2.0, y + bh / 2.0, bw, bh), score
    return best


def analyze(path):
    try:
        img = Image.open(path).convert("RGB")
    except Exception:
        return None, "unreadable"
    if img.width != WORK_WIDTH:
        img = img.resize((WORK_WIDTH, round(img.height * WORK_WIDTH / img.width)), Image.LANCZOS)
    w, h = img.size
    hsv = img.convert("HSV")
    found = {name: badge(hsv, name, w, h) for name in COLORS}
    hero = [n for n in ORDER["hero"] if found[n]]
    if len(hero) == 3:
        kind = "hero"
        ys = [found[n][1] for n in ORDER["hero"]]
        if not ys[0] < ys[1] < ys[2]:
            return None, "badges not in thwart/attack/defense order"
        spacing_px = (ys[2] - ys[0]) / 2.0
    elif found["recover"] and not hero:
        kind = "alter_ego"
        spacing_px = None
    else:
        return None, "badges found: %s" % ", ".join(n for n in found if found[n]) or "none"

    sx, sy = CARD[0] / w, CARD[1] / h
    if spacing_px:
        scale = spacing_px * sy / DEFAULT_SPACING
    else:  # one badge: its size, compared with a hero's badges (measured: BADGE at scale 1)
        bw, bh = found["recover"][2] * sx, found["recover"][3] * sy
        scale = (bw / BADGE[0] + bh / BADGE[1]) / 2
    scale = round(float(scale * SCALE_FACTOR), 2)
    size = ICON * scale
    icons = {}
    for name in ORDER[kind]:
        cx, cy = found[name][0] * sx, found[name][1] * sy
        icons[name] = [round(float(cx - size / 2), 1), round(float(cy - size / 2 + Y_OFFSET), 1)]
    last = icons[ORDER[kind][-1]]
    icons["heart"] = [last[0], round(float(last[1] + HEART_GAP[kind] * HEART_GAP_FACTOR * scale), 1)]
    return {"kind": kind, "scale": scale, "icons": icons, "found": found}, ""


def art_key(name):
    return re.sub(r"[^a-z0-9]", "_", name.lower())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", required=True)
    ap.add_argument("--images", default=".")
    ap.add_argument("--debug", default="")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    text = open(args.json, encoding="utf-8").read()
    data = json.loads(re.sub(r",(\s*[}\]])", r"\1", text))
    if args.debug:
        os.makedirs(args.debug, exist_ok=True)
    done, problems = 0, []
    for card_id, arts in data.items():
        for art_name, art in arts.items():
            langs = [l.upper() for l in art.get("urls", {})]
            # the English image if there is one (positions are the same in every language)
            langs.sort(key=lambda l: l != "EN")
            path = None
            for lang in langs:
                candidate = os.path.join(args.images, lang, "%s_%s.jpg" % (card_id, art_key(art_name)))
                if os.path.exists(candidate):
                    path = candidate
                    break
            if not path:
                problems.append("%s %s: no image" % (card_id, art_name))
                continue
            result, why = analyze(path)
            if not result:
                problems.append("%s %s: %s" % (card_id, art_name, why))
                continue
            meta = art.setdefault("_side_icons_meta", {})
            meta["offsets"] = dict(meta.get("offsets", {}), scale=result["scale"])
            meta["icons"] = result["icons"]
            done += 1
            print("%s %-14s %-9s scale %.2f %s" % (card_id, art_name, result["kind"], result["scale"], result["icons"]))
            if args.debug:
                img = Image.open(path).convert("RGB")
                img = img.resize((WORK_WIDTH, round(img.height * WORK_WIDTH / img.width)))
                draw = ImageDraw.Draw(img)
                for name, b in result["found"].items():
                    if b:
                        cx, cy, bw, bh = b
                        draw.rectangle([cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2], outline=(255, 0, 255), width=2)
                        draw.text((cx + bw / 2 + 2, cy - 5), name[:3], fill=(255, 0, 255))
                img.save(os.path.join(args.debug, os.path.basename(path)))
    print("\n%d arts measured, %d not:" % (done, len(problems)))
    for p in problems:
        print("  " + p)
    if not args.dry_run:
        with open(args.json, "w", encoding="utf-8", newline="\n") as f:
            f.write(json.dumps(data, indent="\t", ensure_ascii=False) + "\n")
        print("written: " + args.json)


if __name__ == "__main__":
    main()
