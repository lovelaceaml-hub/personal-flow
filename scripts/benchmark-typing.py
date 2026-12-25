#!/usr/bin/env python3
"""Measure offline Swift typing paths using a synthetic fixture, optionally at a Git revision."""
from pathlib import Path
import argparse
import json
import subprocess as sp
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
keyboard = Path("ios/KeyboardCore/Sources/KeyboardCore")
shared = Path("shared/PersonalFlowContracts/Sources/PersonalFlowContracts")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("revision", nargs="?", help="Git revision to benchmark, using current fixtures")
parser.add_argument("--check", action="store_true", help="Fail on unmet fixture actions")
parser.add_argument("--baseline", help="Compare against a Git revision and fail on accuracy regression")
parser.add_argument("--json", action="store_true", help="Print machine-readable fixture counts")
args = parser.parse_args()
if args.baseline and args.revision:
    parser.error("--baseline compares the working tree against a revision")
revision = args.revision

def exists(path):
    if revision is None:
        return (root / path).is_file()
    return sp.run(["git", "cat-file", "-e", f"{revision}:{path}"], cwd=root,
                  stdout=sp.DEVNULL, stderr=sp.DEVNULL).returncode == 0

def source(path):
    if revision is None:
        return (root / path).read_bytes()
    return sp.check_output(["git", "show", f"{revision}:{path}"], cwd=root)

files = [
    "TypingBehavior", "SmartPunctuation", "TypingLexicon", "TapCorrection",
    "CorrectionLevel", "SwipeContext", "SwipeDecoder", "SwipeLearning", "KeyboardPredictions",
    "PhrasePredictions", "LearnedVocabulary",
]
with tempfile.TemporaryDirectory(prefix="typing-benchmark-") as folder:
    work = Path(folder)
    optional = ["KeyboardLayout", "KeyboardArrangement", "KeyboardGrid", "SwipeCalibration", "TapCalibration", "TouchEvidence",
                "KeyboardDocument", "SentenceCorrection", "LiteralContext", "JoinedWords", "TypingDecoder", "TouchModel", "WordTree"]
    for name in files + [name for name in optional if exists(keyboard / (name + ".swift"))]:
        data = source(keyboard / (name + ".swift"))
        # Compile only the pure engines together. SmartFormatting is normally in the shared module.
        (work / (name + ".swift")).write_bytes(data.replace(b"import PersonalFlowContracts\n", b""))
    for name in ("english-context.tsv", "english-swipe-lexicon.tsv"):
        (work / name).write_bytes(source(keyboard / "Resources" / name))
    for name in ("english-words.tsv", "english-pairs.tsv"):
        if exists(keyboard / "Resources" / name):
            (work / name).write_bytes(source(keyboard / "Resources" / name))
    (work / "SmartFormatting.swift").write_bytes(source(shared / "SmartFormatting.swift"))
    (work / "main.swift").write_bytes((root / "scripts/typing-benchmark.swift").read_bytes())
    predictions = (work / "KeyboardPredictions.swift").read_text()
    flags = ["-DINDEXED"] if "struct VocabularyIndex" in predictions else []
    if "index: VocabularyIndex?, corrections" in predictions:
        flags.append("-DINDEX_ONLY")
    if (work / "SentenceCorrection.swift").exists():
        flags.append("-DSENTENCE")
    if (work / "TypingDecoder.swift").exists():
        flags.append("-DDECODER")
    (work / "typing-fixtures.tsv").write_bytes((root / "bench/typing-fixtures.tsv").read_bytes())
    sp.run(["swiftc", "-O", "-whole-module-optimization", "-swift-version", "6",
            *flags, *sorted(work.glob("*.swift")), "-o", work / "benchmark"], cwd=work, check=True)
    result = sp.run([work / "benchmark"], cwd=work, check=True, text=True, stdout=sp.PIPE)
    groups = {}
    for line in result.stdout.splitlines():
        if line.startswith("FIXTURE\t"):
            _, group, payload = line.split("\t", 2)
            groups[group] = json.loads(payload)
        elif not args.json:
            print(line)
    if not groups:
        raise SystemExit("No fixture results produced")
    if args.json:
        print(json.dumps(groups, sort_keys=True, indent=2))
    else:
        print("Fixture groups (auto, suggestion, none, wrong, valid changed, unsafe auto, failed, skipped)")
        for group, counts in groups.items():
            print(group, *(counts[k] for k in
                  ("auto", "suggestion", "none", "wrong", "validChanged", "unsafeAuto", "failed", "skipped")))
    if args.check and any(c["failed"] or c["skipped"] or not c["total"] for c in groups.values()):
        raise SystemExit("Required fixture actions failed")

if args.baseline:
    baseline = json.loads(sp.check_output(
        [sys.executable, str(Path(__file__).resolve()), args.baseline, "--json"],
        cwd=root, text=True))
    regressions = []
    for group, current in groups.items():
        previous = baseline.get(group)
        if previous and previous["skipped"] and not previous["total"] and not current["skipped"]:
            continue  # Historical revisions may predate sentence-level checks.
        if not previous or previous["skipped"] or current["skipped"] or current["total"] != previous["total"]:
            regressions.append(group)
            continue
        if (current["wrong"] > previous["wrong"]
                or current["auto"] < previous["auto"]
                or current["validChanged"] > previous["validChanged"]
                or current["auto"] + current["suggestion"] < previous["auto"] + previous["suggestion"]
                or current["failed"] > previous["failed"]):
            regressions.append(group)
    if regressions:
        raise SystemExit("Accuracy regression in " + ", ".join(regressions))
