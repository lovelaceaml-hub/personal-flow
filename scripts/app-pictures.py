#!/usr/bin/env python3
"""Pictures of the app's places on a test simulator, with made-up records.

Usage: app-pictures.py UDID FOLDER

The Debug app must be installed. It adds made-up records to that simulator, so never use one with records
you want to keep. Nothing is recorded or sent. A picture that fails is named and skipped.
"""
import datetime
import json
import sqlite3
import subprocess
import sys
import time
import uuid
from pathlib import Path

APP = "com.anthony.personalflow"
PROFILE = "AFD8B936-502C-4E50-AC29-9C5C0D4D6E80"  # MeetingArchive.defaultProfileID
PAGES = ["place", "end", "meeting", "start", "recording", "transcript", "bar", "keep", "search", "ask"]
OTHER_PAGES = ["today", "today-end", "scratchpad", "scratchpad-end", "note", "voice", "settings", "listening"]
VERY_LARGE = "accessibility-extra-large"
# What opens a page, its name, light or dark, and the text size.
PICTURES = (
    [("pfNotetaker", page, "light", "large") for page in PAGES]
    + [("pfNotetaker", page, "dark", "large") for page in ("place", "recording", "transcript", "ask")]
    + [("pfPage", page, "light", "large") for page in OTHER_PAGES]
    + [("pfPage", page, "dark", "large") for page in ("today", "scratchpad", "sounds", "listening")]
    + [("pfPage", page, "light", VERY_LARGE) for page in ("today", "today-end", "scratchpad-end", "note", "note-end", "sounds", "listening")]
    + [("pfNotetaker", page, "light", VERY_LARGE) for page in ("place", "end", "transcript")]
)
MEETINGS = [
    ("Garden committee", 0, 9, "South side is better. Ask about the water line before we dig.",
     ["We looked at three quotes for the shed.", "We decided to take the cedar shed from the second quote.",
      "Robin will order the shed by Friday.", "Jamie will ask the neighbors about the shared fence."]),
    ("Porch repair", 0, 11, None,
     ["The north railing is loose at two posts.", "We agreed to paint the porch sage green.",
      "Alex will bring paint samples on Tuesday."]),
    ("Book club", 1, 19, None, ["Next month we read a mystery set in Lisbon.", "Sam will book the back room at the cafe."]),
    ("Kitchen remodel with the contractor and the tile store", 6, 14, None,
     ["The counters arrive in the third week.", "We agreed on the white tile with gray grout."]),
]

# Enough to scroll, so the end of each list can be seen above the round button.
DICTATED = [
    ("Can you bring the folding table on Saturday?", 0, 9), ("The seed order is ready. I pick it up after lunch.", 0, 8),
    ("Thank you for the quick answer about the tiles. The white ones are fine.", 1, 17), ("Let us meet at the south gate at ten.", 1, 11),
    ("I will be about ten minutes late.", 1, 9), ("Please water the tomatoes while we are away.", 2, 18),
    ("The new lamp needs a smaller bulb.", 3, 12), ("Two tickets for the evening show, please.", 5, 15),
]
WRITTEN = [
    ("Picnic list", "Lemonade, folding table, sunscreen and a blanket.", 0, 9), ("Shelf sizes", "Two boards at 80 cm and one at 60 cm.", 1, 16),
    ("Questions for the framer", "How long does the oak finish take? Can he do two sizes?", 1, 10), ("Seed swap", "Bring labels, small envelopes and the blue tin.", 2, 17),
    ("Books to return", "The atlas and both cookbooks.", 3, 14), ("Bike repair", "New chain, and look at the rear brake.", 4, 9),
    ("Paint colors", "Sage green for the bench, white for the frame.", 6, 13), ("Trail snacks", "Nuts, apples and the dark chocolate.", 8, 8),
]


def moment(days: int, hour: int) -> float:
    """Seconds since 1970, some days ago at a full hour."""
    day = datetime.datetime.now() - datetime.timedelta(days=days)
    return day.replace(hour=hour, minute=0, second=0, microsecond=0).timestamp()


def apple(seconds: float) -> float:
    return seconds - 978_307_200


def name(text: str) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_URL, text)).upper()


def meeting(title: str, days: int, hour: int, thoughts: str | None, lines: list[str]) -> dict:
    record = {"id": name(title), "title": title, "startedAt": apple(moment(days, hour)), "segments": [], "insights": []}
    for index, line in enumerate(lines):
        part = name(f"{title}{index}")
        record["segments"].append({"id": part, "start": index * 42.0, "end": index * 42.0 + 20, "text": line})
        kind = "decision" if "decided" in line or "agreed" in line else "action" if " will " in line else None
        if kind:
            record["insights"].append({"id": name(f"{title}{index} point"), "kind": kind, "text": line, "segmentIDs": [part]})
    if thoughts:
        record["thoughts"] = thoughts
    return record


def add_records(root: Path) -> None:
    archive = root / "MeetingArchive" / PROFILE
    questions = root / "Questions"
    archive.mkdir(parents=True, exist_ok=True)
    questions.mkdir(parents=True, exist_ok=True)
    records = [meeting(*entry) for entry in MEETINGS]
    for record in records:
        (archive / f"{record['id']}.json").write_text(json.dumps(record))
    porch = records[1]
    said = porch["segments"][1]
    source = {"kind": "meeting", "record": porch["id"], "passage": said["id"], "title": porch["title"],
              "date": porch["startedAt"], "quote": said["text"]}
    turns = [
        {"id": name("first"), "question": "What did we agree about the porch?", "date": apple(moment(0, 12)),
         "answer": "Two things were agreed:\n- The porch is painted sage green.\n- Alex brings paint samples on Tuesday.", "sources": [source], "outcome": {"answered": {}}, "read": [f"meeting {porch['id']}"]},
        {"id": name("second"), "question": "What did we say about the garage?", "date": apple(moment(0, 12)) + 60,
         "answer": "", "sources": [], "outcome": {"nothingFound": {}}, "read": []},
    ]
    conversation = name("conversation")
    (questions / f"{conversation}.json").write_text(json.dumps({"id": conversation, "turns": turns}))
    note, said_then = "Two warm lamps and a timer by the porch steps.", moment(0, 8)
    spoken = "Please leave the ladder on the porch, I will need it on Saturday."
    with sqlite3.connect(root / "personal-flow.db", timeout=20) as database:
        database.execute("INSERT OR REPLACE INTO quick_notes(id,title,body,created_at,updated_at) VALUES(?,?,?,?,?)",
                         (name(note), "Porch light ideas", note, said_then, said_then))
        database.execute("INSERT OR REPLACE INTO history_items(id,source,state,raw_text,delivered_text,word_count,created_at,updated_at) "
                         "VALUES(?,'iphone_keyboard','delivered',?,?,?,?,?)",
                         (name(spoken), spoken, spoken, len(spoken.split()), said_then, said_then))
        for text, days, hour in DICTATED:
            database.execute("INSERT OR REPLACE INTO history_items(id,source,state,raw_text,delivered_text,word_count,created_at,updated_at) "
                             "VALUES(?,'iphone_keyboard','delivered',?,?,?,?,?)",
                             (name(text), text, text, len(text.split()), moment(days, hour), moment(days, hour)))
        for title, text, days, hour in WRITTEN:
            database.execute("INSERT OR REPLACE INTO quick_notes(id,title,body,created_at,updated_at) VALUES(?,?,?,?,?)",
                             (name(title), title, text, moment(days, hour), moment(days, hour)))


def simctl(*words: str, seconds: int = 40) -> str:
    return subprocess.run(["xcrun", "simctl", *words], check=True, capture_output=True, text=True, timeout=seconds).stdout.strip()


SCREENS = {}  # The ones that gave a picture, by device. Another can take a minute to say no each time.


def photograph(device: str, picture: Path) -> None:
    """On a phone with two screens "internal" can fit both. Then the one with the most to see is kept, because a
    screen that is off gives a black picture."""
    refused = None
    if device not in SCREENS:
        try:
            simctl("io", device, "screenshot", "--display=internal", str(picture))
            return
        except subprocess.CalledProcessError as error:
            if "display" not in error.stderr:
                raise
            refused = error
    seen, screens = [], []
    for screen in SCREENS.get(device, range(1, 5)):
        one = picture.with_name(f"{picture.stem}-screen{screen}.png")
        try:
            simctl("io", device, "screenshot", f"--display={screen}", str(one))
            seen.append(one)
            screens.append(screen)
        except subprocess.SubprocessError as error:
            one.unlink(missing_ok=True)
            refused = refused or error
    if not seen:
        raise refused
    SCREENS.setdefault(device, screens)
    seen.sort(key=lambda one: one.stat().st_size)
    seen.pop().replace(picture)
    for one in seen:
        one.unlink()


def library(device: str) -> Path:
    """Where the app keeps its records: the shared group if it has one, or else its own folder."""
    folders = [Path(simctl("get_app_container", device, APP, "data")) / "Library/Application Support/PersonalFlow"]
    groups = subprocess.run(["xcrun", "simctl", "get_app_container", device, APP, "groups"], capture_output=True, text=True, timeout=40).stdout
    folders += [Path(line.split("\t")[-1].strip()) / "flow-data" for line in groups.splitlines() if "/" in line]
    found = [folder for folder in folders if (folder / "personal-flow.db").is_file()]
    if not found:
        raise FileNotFoundError("The app has no library on this simulator yet")
    return max(found, key=lambda folder: (folder / "personal-flow.db").stat().st_mtime)


def opened_library(device: str) -> Path:
    """The app makes its library when it opens as usual. On a new simulator only the self-test has run."""
    simctl("launch", "--terminate-running-process", device, APP, seconds=90)
    until = time.monotonic() + 60
    while True:
        time.sleep(1)
        try:
            root = library(device)
            break
        except FileNotFoundError:
            if time.monotonic() > until:
                raise
    time.sleep(3)  # The tables are made right after the file.
    subprocess.run(["xcrun", "simctl", "terminate", device, APP], capture_output=True, timeout=40)
    return root


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    device, folder = sys.argv[1], Path(sys.argv[2])
    folder.mkdir(parents=True, exist_ok=True)
    add_records(opened_library(device))
    until = time.monotonic() + 600
    taken = 0
    # The app makes this file when its page is up. A slow Mac needs far longer than a quick one.
    is_up = Path(simctl("get_app_container", device, APP, "data")) / "tmp/pf-page-is-up"
    for opens, page, look, size in PICTURES:
        place = "notetaker" if opens == "pfNotetaker" else "app"
        picture = f"{place}-{page}-{look}{'-very-large' if size == VERY_LARGE else ''}.png"
        if time.monotonic() > until:
            print(f"No time left for {picture}")
            continue
        try:
            simctl("ui", device, "appearance", look)
            simctl("ui", device, "content_size", size)
            subprocess.run(["xcrun", "simctl", "terminate", device, APP], capture_output=True, timeout=40)
            is_up.unlink(missing_ok=True)
            simctl("launch", device, APP, f"-{opens}", page, "-pfCalendar", "sample", seconds=90)
            latest = time.monotonic() + 40
            while not is_up.exists() and time.monotonic() < latest:
                time.sleep(0.5)
            if not is_up.exists():
                print(f"No {picture}: the page did not open")
                continue
            time.sleep(3)  # It slides in, and lists fill.
            photograph(device, folder / picture)
            taken += 1
        except subprocess.SubprocessError as error:
            # simctl names the file type first, also when all goes well. The reason comes after it, on more lines.
            said = getattr(error, "stderr", "") or str(error)
            lines = (said.decode(errors="replace") if isinstance(said, bytes) else said).splitlines()  # Bytes after a time limit.
            why = " ".join(line.strip() for line in lines if line.strip() and not line.startswith("Detected file type"))
            print(f"No {picture}: {why[:300]}")
    simctl("ui", device, "appearance", "light")
    simctl("ui", device, "content_size", "large")
    # Last, because the check keeps only the end of what is printed.
    screens = subprocess.run(["xcrun", "simctl", "io", device, "enumerate"], capture_output=True, text=True, timeout=40).stdout
    for line in [line.strip() for line in screens.splitlines() if "screen" in line.lower() or "power" in line.lower()][:12]:
        print(f"  {line}")
    print(f"{taken} of {len(PICTURES)} pictures of the app")
    return 0 if taken else 1


if __name__ == "__main__":
    sys.exit(main())
