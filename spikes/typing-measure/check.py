#!/usr/bin/env python3
"""check.py out-folder: prints what came out, for the proof steps."""
import json, sys, os
d = sys.argv[1]
def load(n):
    p = os.path.join(d, n + ".jsonl")
    return [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []
a = load("proof"); ex = next((t for t in a if t["id"] == "exact"), None)
if ex: print("exact sentence:", "PASS" if ex["text"].strip().lower() == "let me know when you get home tonight" else "FAIL", repr(ex["text"]))
for t in a:
    lit = ""
    if t["id"].startswith(("offset", "nonsense")): lit = " literal before space: " + repr(next((x[1] for x in reversed(t.get("log", [])) if x[1] and not x[1].endswith(" ")), ""))
    rate = f' {t["taps"] / t["typing_s"]:.1f} taps/s' if t["id"].startswith("speed") and t["typing_s"] else ""
    print(f'{t["id"]:24} {t["text"]!r}{lit}{rate}')
    s = t["after_space"]
    for x, y in zip(s, s[1:]):
        if not y.startswith(x): print(f'{"":24} earlier text changed: {x!r} -> {y!r}')
one = {t["id"]: t["text"] for t in a if t["id"].startswith("n") and t["id"][1:].isdigit()}; two = {t["id"]: t["text"] for t in load("noisy-again")}
if one and two:
    print("noisy twice:", "IDENTICAL" if one == two else "DIFFERENT")
    for k in one:
        if one[k] != two.get(k): print("  ", k, repr(one[k]), "|", repr(two.get(k)))
for t in load("learn"): print(f'{t["id"]:24} {t["text"]!r}')
for n in ("proof", "mine"):
    l = [t for t in load(n) if not t["id"].startswith("look")]
    if l: print(f'{n}: {sum(t["taps"] for t in l) / max(sum(t["trial_s"] for t in l), .001):.1f} taps/s including clearing and settling')
for n in ("proof", "mine"):
    l = load(n)
    if l: print(f"{n}: {sum(t['attempt'] > 1 for t in l)} of {len(l)} typed again, {sum(t['lost'] > 0 for t in l)} still short of letters")
