#!/usr/bin/env python3
"""Pictures of Notetaker and Ask AI on a test simulator, with made-up records.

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
PICTURES = [(page, "light") for page in PAGES] + [(page, "dark") for page in ("place", "recording", "transcript", "ask")]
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


def simctl(*words: str, seconds: int = 40) -> str:
    return subprocess.run(["xcrun", "simctl", *words], check=True, capture_output=True, text=True, timeout=seconds).stdout.strip()


def photograph(device: str, picture: Path) -> None:
    """On a phone with two screens "internal" can fit both. Then the one with the most to see is kept, because a
    screen that is off gives a black picture."""
    try:
        simctl("io", device, "screenshot", "--display=internal", str(picture))
        return
    except subprocess.CalledProcessError as error:
        if "display" not in error.stderr:
            raise
        refused = error
    seen = []
    for screen in range(1, 5):
        one = picture.with_name(f"{picture.stem}-screen{screen}.png")
        try:
            simctl("io", device, "screenshot", f"--display={screen}", str(one))
            seen.append(one)
        except subprocess.CalledProcessError:
            one.unlink(missing_ok=True)
    if not seen:
        raise refused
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
    until = time.monotonic() + 240
    taken = 0
    for page, look in PICTURES:
        picture = f"notetaker-{page}-{look}.png"
        if time.monotonic() > until:
            print(f"No time left for {picture}")
            continue
        try:
            simctl("ui", device, "appearance", look)
            simctl("launch", "--terminate-running-process", device, APP, "-pfNotetaker", page, "-pfCalendar", "sample")
            time.sleep(6)
            photograph(device, folder / picture)
            taken += 1
        except subprocess.SubprocessError as error:
            # simctl names the file type first, also when all goes well. The reason comes after it, on more lines.
            lines = (getattr(error, "stderr", "") or str(error)).splitlines()
            why = " ".join(line.strip() for line in lines if line.strip() and not line.startswith("Detected file type"))
            print(f"No {picture}: {why[:300]}")
    simctl("ui", device, "appearance", "light")
    print(f"{taken} of {len(PICTURES)} pictures of Notetaker")
    return 0 if taken else 1


if __name__ == "__main__":
    sys.exit(main())
