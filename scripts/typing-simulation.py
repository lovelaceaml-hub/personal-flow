#!/usr/bin/env python3
"""Type made-up messages with an unsteady finger and count what the keyboard leaves wrong.

  run      build the engine here, or at --revision, type the taps and print the counts
  taps     write the same taps as JSON for another keyboard
  score    count the result of another keyboard, one {"id", "text"} per line

How the finger is simulated, what the counts mean and where the numbers come from is in bench/typing-benchmark.md.
"""
import argparse
import hashlib
import json
import random
import re
import subprocess as sp
import sys
import tempfile
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KEYBOARD = "ios/KeyboardCore/Sources/KeyboardCore"
DRIVER = "scripts/typing-simulation.swift"
SOURCES = """TypingBehavior SmartPunctuation TypingLexicon TapCorrection SwipeContext SwipeDecoder
SwipeLearning KeyboardPredictions PhrasePredictions LearnedVocabulary KeyboardLayout KeyboardArrangement KeyboardGrid
SwipeCalibration SentenceCorrection LiteralContext KeyboardDocument KeyboardEdits PendingEdits SwipeResult
CorrectionPreferences""".split()
# The engine before the decoder has the first two files, and the decoder has the others.
SOME = [f"{KEYBOARD}/{name}" for name in ("JoinedWords.swift", "TapCalibration.swift", "TouchEvidence.swift", "WordTree.swift", "TouchModel.swift", "TypingDecoder.swift", "Resources/english-words.tsv", "Resources/english-pairs.tsv")]

# Spread is the standard deviation of a tap, in key widths across and row heights down. The other numbers are
# chances: a skipped or extra letter per letter, a swapped pair per word, a missed space per space.
SPEEDS = {
    "careful": dict(x=0.23, y=0.15, skip=0.002, extra=0.0025, swap=0.003, nospace=0.005),
    "normal": dict(x=0.27, y=0.17, skip=0.010, extra=0.010, swap=0.004, nospace=0.015),
    "fast": dict(x=0.30, y=0.19, skip=0.015, extra=0.010, swap=0.008, nospace=0.030),
}
PEOPLE = 6
ROWS = [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)]
PLACE = {letter: (offset + i, row) for row, (letters, offset) in enumerate(ROWS) for i, letter in enumerate(letters)}
SPACE = (4.9, 3)


def sentences(path):
    """Each sentence is typed by itself, without its punctuation."""
    for line in path.read_text().splitlines():
        for part in re.split(r"[.?!]+", line):
            words = re.sub(r"[^A-Za-z' ]", "", part).split()
            if len(words) > 1:
                yield words


def land(key, x, y):
    """Keep a tap on the letters or Space. Shift, Delete and the bottom corners are not simulated."""
    column, row = SPACE if key == "space" else PLACE[key.lower()]
    px, py = column + x, min(3.45, max(-0.45, row + y))
    if round(py) == 3 and key != "space" and not 3.0 <= px <= 6.8:
        py = 2.45
    if round(py) == 3:
        px = min(6.8, max(3.0, px))
    else:
        letters, offset = ROWS[round(py)]
        px = min(offset + len(letters) - 0.55, max(offset - 0.45, px))
    return round(px - column, 3), round(py - row, 3)


class Finger:
    def __init__(self, speed, person, seed):
        self.random = random.Random(f"{seed} {speed} {person}")
        self.speed = dict(SPEEDS[speed])
        # People differ: some are steadier, and most land a little beside the middle of the key.
        steadiness = self.random.uniform(0.8, 1.2)
        self.speed["x"] *= steadiness
        self.speed["y"] *= steadiness
        self.lean = self.random.gauss(0, 0.06), self.random.gauss(0.05, 0.05)

    def tap(self, key):
        across = self.random.gauss(0, 0.8) if key == "space" else self.random.gauss(self.lean[0], self.speed["x"])
        return (key, *land(key, across, self.random.gauss(self.lean[1], self.speed["y"])))

    def message(self, words):
        """Taps, and for each tap the word it belongs to, or -1 for a space."""
        taps, owners = [], []
        chance = lambda name: self.random.random() < self.speed[name]
        for n, word in enumerate(words):
            keys = [c.lower() for c in word if c != "'"]
            if len(keys) > 2 and chance("swap"):
                i = self.random.randrange(len(keys) - 1)
                keys[i], keys[i + 1] = keys[i + 1], keys[i]
            for i, key in enumerate(keys):
                if len(keys) > 2 and i and chance("skip"):
                    continue
                for _ in range(2 if chance("extra") else 1):
                    taps.append(self.tap(key))
                    owners.append(n)
            if n == len(words) - 1 or not chance("nospace"):
                taps.append(self.tap("space") if n < len(words) - 1 else ("space", 0, 0))
                owners.append(-1)
        return taps, owners

    def exact(self, token):
        """The same finger, but every tap lands on the key it aimed at."""
        taps = []
        for letter in token:
            for _ in range(200):
                x, y = self.random.gauss(self.lean[0], self.speed["x"]), self.random.gauss(self.lean[1], self.speed["y"])
                if abs(x) < 0.44 and abs(y) < 0.44:
                    break
            else:
                x = y = 0
            taps.append((letter, round(x, 3), round(y, 3)))
        return taps + [("space", 0, 0)]


def slip(random, words, common):
    """One plain slip in one word: a neighbor key, two letters swapped, one left out or one typed twice."""
    for _ in range(20):
        n = random.randrange(len(words))
        word = words[n].lower()
        if "'" in word or len(word) < 3:
            continue
        kind = random.choice(["neighbor", "swapped", "left out", "doubled"])
        i = random.randrange(len(word) - 1)
        if kind == "neighbor":
            column, row = PLACE[word[i]]
            near = [k for k, (c, r) in PLACE.items() if k != word[i] and r == row and abs(c - column) <= 1]
            typed = word[:i] + random.choice(near) + word[i + 1:]
        elif kind == "swapped":
            typed = word[:i] + word[i + 1] + word[i] + word[i + 2:]
        elif kind == "left out":
            typed = word[:i + 1] + word[i + 2:]
        else:
            typed = word[:i + 1] + word[i:]
        # "form" for "from" is a word by itself, so nothing in the letters shows the slip.
        if typed != word and typed not in common:
            return n, kind, typed
    return None


def trials(which, speeds, limit=None):
    """Every trial with its answer. The same seed gives the same taps for every keyboard and revision.
    The end of each name comes from its taps, so a result of other taps is never counted."""
    for trial in made_up(which, speeds, limit):
        taps = json.dumps([trial["before"], trial["taps"]])
        yield trial | dict(id=f"{trial['id']}-{hashlib.sha256(taps.encode()).hexdigest()[:8]}")


def made_up(which, speeds, limit):
    texts = list(sentences(ROOT / f"bench/typing-messages-{which}.txt"))[:limit]
    # Accents are typed by holding a key, so these words are typed without them.
    keep = [unaccented(line).split("\t") for line in (ROOT / f"bench/typing-keep-{which}.tsv").read_text().splitlines()]
    keep = [row for row in keep if row[2].isascii() and row[2].isalpha()][:limit]
    common = {line.split("\t")[0] for line in (ROOT / KEYBOARD / "Resources/english-swipe-lexicon.tsv").read_text().splitlines()}
    chooser = random.Random(f"slips {which}")
    for i, words in enumerate(texts):
        if made := slip(chooser, words, common):
            n, kind, typed = made
            spelled = [w.lower().replace("'", "") for w in words]
            spelled[n] = typed
            yield dict(id=f"slip-{i}", kind="slip", speed="plain slips", person="slips", before="", words=words, word=n,
                       slip=kind, taps=[("space" if c == " " else c, 0, 0) for c in " ".join(spelled) + " "])
    for speed in speeds:
        fingers = [Finger(speed, person, which) for person in range(PEOPLE)]
        for person, finger in enumerate(fingers):
            for i, words in enumerate(texts):
                if i % PEOPLE == person:
                    taps, owners = finger.message(words)
                    yield dict(id=f"{speed}-{i}", kind="message", speed=speed, person=f"{speed}{person}", before="",
                               words=words, taps=taps, owners=owners)
            for i, (group, before, token) in enumerate(keep):
                if i % PEOPLE == person:
                    # At the start of a sentence the keyboard gives the capital by itself.
                    shift = any(c.isupper() for c in (token if before and before[-1] not in ".?!" else token[1:]))
                    yield dict(id=f"{speed}-keep-{i}", kind=group, speed=speed, person=f"{speed}{person}", shift=shift,
                               before=before + " " if before else "", token=token, taps=finger.exact(token))


def unaccented(text):
    return "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c))


def plain(text):
    """The words alone: without capitals, accents and punctuation. A digit stays, so "home5" is not "home"."""
    return re.sub(r"[^a-z0-9' ]", "", re.sub(r"\s", " ", unaccented(text).lower().replace("’", "'")))


def right_words(wanted, text):
    """Which wanted words are in the text, in order."""
    got = plain(text).split()
    # The longest run of words both have, in order.
    best = [[0] * (len(got) + 1) for _ in range(len(wanted) + 1)]
    for a in reversed(range(len(wanted))):
        for b in reversed(range(len(got))):
            best[a][b] = best[a + 1][b + 1] + 1 if wanted[a] == got[b] else max(best[a + 1][b], best[a][b + 1])
    good, a, b = set(), 0, 0
    while a < len(wanted) and b < len(got):
        if wanted[a] == got[b]:
            good.add(a)
            a, b = a + 1, b + 1
        elif best[a + 1][b] >= best[a][b + 1]:
            a += 1
        else:
            b += 1
    return good


def pieces(trial, typed):
    """Split a message where a space was meant and a space was typed. Gives (first word, last word, letters, last tap)."""
    first, letters = 0, ""
    for n, (key, owner) in enumerate(zip(typed, trial["owners"])):
        if owner == -1 and key == " ":
            last = trial["owners"][n - 1] if n else 0
            yield first, max(first, last), letters, n
            first, letters = max(first, last) + 1, ""
        else:
            letters += key


def count(items, results):
    """Counts per speed. A result has the final text, and for this keyboard the keys and the bar at each space.
    What was mistyped comes from the nearest key, so it is the same for every keyboard."""
    totals, misses = defaultdict(Counter), []
    for trial in items:
        result = results.get(trial["id"])
        c = totals[trial["speed"]]
        if result is None:
            c["not typed"] += 1
            continue
        keys = [nearest(*tap) for tap in trial["taps"]]
        if trial["kind"] == "slip":
            wanted = [plain(word) for word in trial["words"]]
            size = "short" if len(wanted[trial["word"]]) < 5 else "long"
            fixed = trial["word"] in right_words(wanted, result["text"])
            for name in ("all", size, trial["slip"]):
                c["slips " + name] += 1
                c["slips fixed " + name] += fixed
            if not fixed:
                misses.append((trial["speed"], trial["slip"], wanted[trial["word"]], result["text"]))
            continue
        if trial["kind"] != "message":
            # Another keyboard is not given Shift, so a word that needs it is not compared with it.
            shifted = "typed" in result and trial["shift"]
            if trial["shift"] and not shifted:
                continue
            name = "shifted words" if shifted else "kept words"
            c[name] += 1
            # A capital, a curly apostrophe or a restored accent is not a change of the word.
            last = plain(result["text"]).split()[-1:]
            if last != [trial["token"].lower()]:
                c[name + " changed"] += 1
                c["changed " + trial["kind"]] += 1
                misses.append((trial["speed"], trial["kind"], trial["token"], result["text"]))
            continue
        wanted = [plain(word) for word in trial["words"]]
        good = right_words(wanted, result["text"])
        c["words"] += len(wanted)
        c["wrong before"] += len(wanted) - len(right_words(wanted, "".join(keys)))
        c["wrong after"] += len(wanted) - len(good)
        c["words too many"] += max(0, len(plain(result["text"]).split()) - len(wanted))
        bars = result.get("bars")
        for first, last, letters, end in pieces(trial, keys):
            intended = wanted[first:last + 1]
            fixed = all(n in good for n in range(first, last + 1))
            if letters == " ".join(intended):
                c["good"] += 1
                if not fixed:
                    c["good broken"] += 1
                    misses.append((trial["speed"], "broken", " ".join(intended), result["text"]))
            elif letters == " ".join(intended).replace("'", ""):
                c["apostrophe left out"] += 1
                c["apostrophe put back"] += fixed
            else:
                kind = "missed space" if last > first else "short" if len(intended[0]) < 5 else "long"
                c["mistyped"] += 1
                c["mistyped " + kind] += 1
                if fixed:
                    c["fixed"] += 1
                    c["fixed " + kind] += 1
                    continue
                offered = False
                if bars is not None:
                    place = result["typed"][:end + 1].count(" ")
                    offered = 0 < place <= len(bars) and any(
                        plain(word) == " ".join(intended) for word in bars[place - 1].split("|"))
                    c["bars"] += 1
                    c["offered"] += offered
                misses.append((trial["speed"], "offered" if offered else "missed",
                               f"{letters} for {' '.join(intended)}", result["text"]))
    return totals, misses


def show(totals, times=()):
    share = lambda part, whole: f"{part} of {whole} ({100 * part / whole:.1f}%)" if whole else "none"

    def missing(c):
        if c["not typed"]:
            print("  messages without a result   ", c["not typed"])

    for speed, c in totals.items():
        if speed == "plain slips":
            print("\nOne plain slip in a message")
            for name in ("all", "short", "long", "neighbor", "swapped", "left out", "doubled"):
                print(f"  {name:<28}", share(c["slips fixed " + name], c["slips " + name]))
            missing(c)
            continue
        print(f"\n{speed}: {c['words']} words")
        print("  wrong words, no correction  ", share(c["wrong before"], c["words"]))
        print("  wrong words left            ", share(c["wrong after"], c["words"]))
        print("  mistyped, made right        ", share(c["fixed"], c["mistyped"]))
        for kind in ("short", "long", "missed space"):
            print(f"    {kind:<26}", share(c["fixed " + kind], c["mistyped " + kind]))
        print("  words too many              ", c["words too many"])
        if c["bars"]:
            print("  left wrong, right one in bar", share(c["offered"], c["bars"]))
        print("  good words broken           ", share(c["good broken"], c["good"]))
        print("  apostrophe put back         ", share(c["apostrophe put back"], c["apostrophe left out"]))
        print("  names, slang, codes changed ", share(c["kept words changed"], c["kept words"]))
        if c["shifted words"]:
            print("    typed with Shift          ", share(c["shifted words changed"], c["shifted words"]))
        missing(c)
    for kind, name, *values in times:
        if kind == "LOAD":
            empty, loaded, highest = map(float, values)
            print(f"\nWord lists ready after {float(name):.0f} ms. Memory: {empty:.1f} MB before, {loaded:.1f} MB with the lists,"
                  f" {highest:.1f} MB at its highest")
            continue
        number, *values = values
        half, most, nearly, worst = (float(value) / 1000 for value in values)
        print(f"\nTime per {name}: median {half:.2f} ms, 95% under {most:.2f}, 99% under {nearly:.2f}, worst {worst:.1f}"
              f" ({number} taps)")


def build(folder, revision, simulator):
    def source(path):
        if revision:
            return sp.check_output(["git", "show", f"{revision}:{path}"], cwd=ROOT)
        return (ROOT / path).read_bytes()
    names = SOURCES
    # Revisions with separate correction settings expect a sentence switch and their original enum.
    legacy = revision and not sp.run(["git", "cat-file", "-e", f"{revision}:{KEYBOARD}/CorrectionLevel.swift"],
                                     cwd=ROOT, stderr=sp.DEVNULL).returncode
    if legacy:
        names = [*names, "CorrectionLevel"]
    for name in names:
        (folder / f"{name}.swift").write_bytes(source(f"{KEYBOARD}/{name}.swift").replace(b"import PersonalFlowContracts\n", b""))
    for name in ("english-context.tsv", "english-swipe-lexicon.tsv"):
        (folder / name).write_bytes(source(f"{KEYBOARD}/Resources/{name}"))
    present = sp.check_output(["git", "ls-tree", "-r", "--name-only", revision or "HEAD", "--", *SOME], cwd=ROOT, text=True)
    for path in present.splitlines():
        (folder / Path(path).name).write_bytes(source(path))
    (folder / "SmartFormatting.swift").write_bytes(
        source("shared/PersonalFlowContracts/Sources/PersonalFlowContracts/SmartFormatting.swift"))
    # The driver stays the same, so that two revisions are measured the same way.
    (folder / "main.swift").write_bytes((ROOT / DRIVER).read_bytes())
    target = []
    if simulator:
        sdk = sp.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
        target = ["-target", "arm64-apple-ios26.0-simulator", "-sdk", sdk]
    if "TypingDecoder" in present:
        target += ["-D", "DECODER"]
    if legacy:
        target += ["-D", "LEGACY_SETTINGS"]
    sp.run(["swiftc", "-O", "-whole-module-optimization", "-swift-version", "6", *target,
            *sorted(folder.glob("*.swift")), "-o", folder / "simulation"], cwd=folder, check=True)


def run(args, items):
    with tempfile.TemporaryDirectory(prefix="typing-simulation-") as name:
        folder = Path(name).resolve()
        build(folder, args.revision, args.simulator)
        (folder / "taps.tsv").write_text("".join(
            f"{t['id']}\t{t['person']}\t{t['before']}\t{' '.join(f'{k}:{x}:{y}' for k, x, y in t['taps'])}\n" for t in items))
        command = [folder / "simulation", folder / "taps.tsv", "none" if args.no_checker else "checker"]
        if args.simulator:
            command = ["xcrun", "simctl", "spawn", args.simulator, *command]
        output = sp.run(command, cwd=folder, check=True, text=True, stdout=sp.PIPE).stdout
    results, times = {}, []
    for line in output.splitlines():
        fields = line.split("\t")
        if fields[0] in ("TIME", "LOAD"):
            times.append(fields)
        else:
            results[fields[0]] = dict(typed=fields[1], text=fields[2], bars=fields[3].split("/"))
    return results, times


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["run", "taps", "score"])
    parser.add_argument("file", nargs="?", help="where taps are written, or the results to score")
    parser.add_argument("--set", default="tune", choices=["tune", "heldout"], dest="which")
    parser.add_argument("--speed", action="append", choices=list(SPEEDS))
    parser.add_argument("--revision", help="use the engine of this Git revision")
    parser.add_argument("--simulator", help="run inside this iPhone simulator, with its own spelling checker")
    parser.add_argument("--no-checker", action="store_true", help="only the keyboard's own words")
    parser.add_argument("--missed-spaces", type=float, metavar="CHANCE", help="chance per space at every speed, for example 0.05")
    parser.add_argument("--limit", type=int, help="use only the first messages")
    parser.add_argument("--misses", type=int, default=0, help="print this many failures, for the tune set only")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.missed_spaces is not None:
        for speed in SPEEDS.values():
            speed["nospace"] = args.missed_spaces
    items = list(trials(args.which, args.speed or list(SPEEDS), args.limit))
    if args.action == "taps":
        # The words before a kept word are typed too, each key in its middle.
        lead = lambda text: [("space" if c == " " else c.lower(), 0, 0) for c in text]
        Path(args.file).write_text(json.dumps([dict(id=t["id"], taps=lead(t["before"]) + t["taps"]) for t in items]))
        return
    times = []
    if args.action == "run":
        results, times = run(args, items)
    else:
        # Another keyboard reports only its text.
        results = {row["id"]: dict(text=row["text"]) for row in map(json.loads, Path(args.file).read_text().splitlines())}
        if others := results.keys() - {t["id"] for t in items}:
            sys.exit(f"{len(others)} results belong to other taps. Use the same --set, --speed, --limit and --missed-spaces.")
    totals, misses = count(items, results)
    if args.json:
        print(json.dumps(dict(counts=totals, times=times), indent=1, sort_keys=True))
    else:
        show(totals, times)
    if args.misses:
        if args.which != "tune":
            sys.exit("The held-out messages stay unread. Look at the tune set.")
        for miss in random.Random(1).sample(misses, min(args.misses, len(misses))):
            print(*miss, sep=" | ")


def nearest(key, x, y):
    column, row = SPACE if key == "space" else PLACE[key.lower()]
    px, py = column + x, row + y
    if round(py) == 3:
        return " "
    letters, offset = ROWS[round(py)]
    return letters[min(len(letters) - 1, max(0, round(px - offset)))]


if __name__ == "__main__":
    main()
