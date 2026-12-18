#!/usr/bin/env python3
"""Measure offline Swift typing paths using a synthetic fixture, optionally at a Git revision."""
from pathlib import Path
import subprocess as sp
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
keyboard = Path("ios/KeyboardCore/Sources/KeyboardCore")
shared = Path("shared/PersonalFlowContracts/Sources/PersonalFlowContracts")
revision = sys.argv[1] if len(sys.argv) > 1 else None

def source(path):
    if revision is None:
        return (root / path).read_bytes()
    return sp.check_output(["git", "show", f"{revision}:{path}"], cwd=root)

files = [
    "TypingBehavior", "SmartPunctuation", "TypingLexicon", "TapCorrection", "JoinedWords",
    "CorrectionLevel", "SwipeContext", "SwipeDecoder", "SwipeLearning", "KeyboardPredictions",
    "PhrasePredictions", "LearnedVocabulary",
]
with tempfile.TemporaryDirectory(prefix="typing-benchmark-") as folder:
    work = Path(folder)
    for name in files:
        data = source(keyboard / (name + ".swift"))
        # Compile only the pure engines together. SmartFormatting is normally in the shared module.
        (work / (name + ".swift")).write_bytes(data.replace(b"import PersonalFlowContracts\n", b""))
    for name in ("english-context.tsv", "english-swipe-lexicon.tsv"):
        (work / name).write_bytes(source(keyboard / "Resources" / name))
    (work / "SmartFormatting.swift").write_bytes(source(shared / "SmartFormatting.swift"))
    (work / "main.swift").write_bytes((root / "scripts/typing-benchmark.swift").read_bytes())
    flags = ["-DINDEXED"] if "struct VocabularyIndex" in (work / "KeyboardPredictions.swift").read_text() else []
    sp.run(["swiftc", "-O", "-whole-module-optimization", "-swift-version", "6",
            *flags, *sorted(work.glob("*.swift")), "-o", work / "benchmark"], cwd=work, check=True)
    sp.run([work / "benchmark"], cwd=work, check=True)
