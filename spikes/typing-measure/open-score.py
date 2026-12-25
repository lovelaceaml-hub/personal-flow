"""Reads the PFOPEN lines of one run: how long opening, the word lists and each keyboard's first keys take."""
import re
import statistics
import sys
rows = [(m[1], m[2], float(m[3])) for m in re.finditer(r"PersonalFlowKeyboard\[(\d+).*?PFOPEN (\w+) ([\d.]+)", open(sys.argv[1]).read())]
opened, lists, keys, lift, start, load = [], [], [], None, None, None
for pid, kind, at in rows:
    if kind == "load":
        load, lift = at, None
        keys.append((pid, []))
    elif kind == "appear" and load:
        opened.append((at - load) * 1000)
        load = None
    elif kind == "lists":
        start = at
    elif kind == "ready" and start:
        lists.append((at - start) * 1000)
        start = None
    elif kind == "lift":
        lift = at
    elif kind == "insert" and lift and keys:
        keys[-1][1].append((at - lift) * 1000)
        lift = None


def show(name, values):
    if values:
        print(f"{name}: {len(values)}, first {values[0]:.1f}, median {statistics.median(values):.1f}, longest {max(values):.1f} ms")


keys = [k for _, k in keys if k]
show("opening, load to appear", opened)
show("word lists, off the main thread", lists)
show("first key of each keyboard, lift to insertion", [k[0] for k in keys])
show("second to fifth key", [x for k in keys for x in k[1:5]])
show("all later keys", [x for k in keys for x in k[5:]])
