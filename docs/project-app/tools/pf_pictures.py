#!/usr/bin/env python3
"""Prepare real screen pictures for Studio, and write the list the app reads (record/previews).

  python3 docs/project-app/tools/pf_pictures.py MANIFEST OUT [--assets ASSETS.json]

MANIFEST is a JSON list kept outside the repository. Each entry says honestly what a picture is:
  id, file      a short id and the picture on this computer
  title         what the screen is
  app, node     the app and the part of the product map it shows, and "shows": other parts seen in it
  size          phone, foldable, desktop or keyboard
  theme, role   light or dark, and owner or family
  state         live      made from the same screen code as the installed version
                preview   made from a branch that is not what is installed
  build         the version it came from, in words, and "branch" when there is one
  commit, files the commit it was made from and the source paths it shows. With both, every refresh compares them with
                the installed commit and corrects "state" by itself. Without them a picture is never called live
  taken         when the picture was made (UTC), and "note": anything else true about it
Only pictures with made-up words in them may be listed: never one that shows real dictated text.

It writes OUT/<id>.jpg for uploading as the app's assets, and OUT/previews.json. After the upload, run it again
with --assets, a JSON object of picture id to asset id. An entry without an asset is left out of the list.
Needs Pillow for the resizing."""
import argparse
import datetime as dt
import json
from pathlib import Path
from zoneinfo import ZoneInfo

SIZES = {"phone", "foldable", "tablet", "desktop", "tv", "keyboard"}
WIDEST = {"phone": 780, "foldable": 1300, "tablet": 1300, "desktop": 1500, "tv": 1500, "keyboard": 1000}


def las_vegas_day(at: str) -> str:
    return dt.datetime.fromisoformat(at.replace("Z", "+00:00")).astimezone(ZoneInfo("America/Los_Angeles")).date().isoformat()


def check(entry: dict) -> None:
    missing = [k for k in ("id", "file", "title", "app", "size", "theme", "state", "build", "taken") if not entry.get(k)]
    if missing:
        raise SystemExit(f"{entry.get('id', '(no id)')}: missing {', '.join(missing)}")
    if entry["size"] not in SIZES or entry["state"] not in ("live", "preview") or entry["theme"] not in ("light", "dark"):
        raise SystemExit(f"{entry['id']}: size, state or theme is not one the app knows")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("manifest")
    parser.add_argument("out")
    parser.add_argument("--assets")
    args = parser.parse_args()
    entries = json.loads(Path(args.manifest).read_text())
    assets = json.loads(Path(args.assets).read_text()) if args.assets else {}
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    ids = [e.get("id") for e in entries]
    if len(ids) != len(set(ids)):
        raise SystemExit("two pictures have the same id")
    from PIL import Image

    items = []
    for entry in entries:
        check(entry)
        target = out / f"{entry['id']}.jpg"
        with Image.open(entry["file"]) as image:
            image = image.convert("RGB")
            widest = WIDEST[entry["size"]]
            if image.width > widest:
                image = image.resize((widest, round(image.height * widest / image.width)), Image.LANCZOS)
            image.save(target, "JPEG", quality=82, optimize=True)
            item = {k: v for k, v in entry.items() if k != "file"}
            item.update(w=image.width, h=image.height, role=entry.get("role", "owner"))
        if entry["id"] in assets:
            item["asset"] = assets[entry["id"]]
            items.append(item)
        elif not args.assets:
            items.append(item)
    built = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    through = max((las_vegas_day(i["taken"]) for i in items), default=las_vegas_day(built))
    (out / "previews.json").write_text(json.dumps({"built": built, "through": through, "items": items}, ensure_ascii=False, indent=1) + "\n")
    print(f"{len(items)} of {len(entries)} pictures listed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
