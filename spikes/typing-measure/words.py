"""How many common words Apple's checker accepts, and how many the keyboard's own list lacks."""
import subprocess as sp, sys
from pathlib import Path
from wordfreq import top_n_list, zipf_frequency
here = Path(__file__).resolve().parent
words = [w for w in top_n_list("en", 120000) if w.isascii() and w.replace("'", "").isalpha()][:100000]
Path("words.txt").write_text("\n".join(words))
out = sp.check_output(["xcrun", "simctl", "spawn", sys.argv[1], str(Path("words").resolve()), str(Path("words.txt").resolve())], text=True)
rows = [l.split("\t") for l in out.splitlines()]
Path("words-checked.tsv").write_text(out)
ours = {l.split("\t")[0] for l in (here.parents[1] / "ios/KeyboardCore/Sources/KeyboardCore/Resources/english-swipe-lexicon.tsv").read_text().splitlines()}
print("keyboard list:", len(ours), "words. Open list: wordfreq, English, ASCII words")
print("rank up to | zipf | Apple accepts as typed | or with a capital | in our list | Apple accepts, ours lacks")
for lo, hi in [(0, 1000), (0, 5000), (0, 10000), (0, 14000), (0, 20000), (0, 30000), (0, 50000), (0, 100000), (14000, 20000), (20000, 30000), (30000, 50000), (50000, 100000)]:
    part = rows[lo:hi]
    a = sum(r[1] == "1" for r in part); b = sum("1" in r[1:] for r in part); o = sum(r[0] in ours for r in part)
    m = sum("1" in r[1:] and r[0] not in ours for r in part)
    print(f"{lo}-{hi} | {zipf_frequency(part[-1][0], 'en')} | {a} ({100*a/len(part):.1f}%) | {b} ({100*b/len(part):.1f}%) | {o} | {m}")
