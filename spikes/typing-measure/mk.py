#!/usr/bin/env python3
"""mk.py: writes the proof trials into trials/. T(id, text) = exact key centres; noise(text, seed, sd) = random offsets."""
import json, random
def taps(s): return [["space" if c == " " else c, 0, 0] for c in s]
def T(i, s, end=" "): return {"id": i, "taps": taps(s + end)}
def noise(i, s, seed, sx, sy):
    r = random.Random(seed)
    return {"id": i, "taps": [["space" if c == " " else c, round(r.gauss(0, sx), 3) if c != " " else 0, round(r.gauss(0, sy), 3) if c != " " else 0] for c in s + " "]}
def w(n, l): json.dump(l, open(f"trials/{n}.json", "w"), indent=0)
S = "let me know when you get home tonight"
proof = [T("exact", S)]
for x in ["thsnkd", "tomoreoe", "teh", "dont"]: proof += [T("slip:" + x, x)]
proof += [T("slip-mid:thsnkd", "thsnkd for the help"), T("slip-mid:tomoreoe", "see you tomoreoe morning"), T("slip-mid:teh", "i am at teh store"), T("slip-mid:dont", "i dont think so")]
for x in ["letme", "lerme", "ketme", "lemetg", "pleasecallme"]:
    proof += [T("alone:" + x, x), T("start:" + x, x + " know when you get home"), T("mid:" + x, "ok " + x + " know when you get home")]
proof += [T("mid2:pleasecallme", "can you pleasecallme when you are home"), T("punct", "ok, are you home? yes! great. it's fine"),
          T("control:off", "zxqv")]
w("proof", proof)
base = [S, "can you please call me when you are home", "i think we should leave before six", "thanks for the help with dinner last night", "see you tomorrow morning at the station"]
w("noisy", [noise(f"n{i}", s, 100 + i, 0.28, 0.22) for i, s in enumerate(base)])
# offset landing: words where the neighbour is typed by an offset of 0.6 pitch from the wanted letter's left neighbour
off = []
for d in (0.4, 0.45, 0.5, 0.55, 0.6): off.append({"id": f"offset{d}", "taps": [["g", d, 0]] * 1 + [["a", 0, 0]] * 0 + [["space", 0, 0]]})
for d in (0.4, 0.6): off.append({"id": f"nonsense{d}", "taps": [[c, d, 0] for c in "wrw"] + [["space", 0, 0]]})
w("offset", off)
# speed: the same sentence and the same noise at three speeds
sp = []
for ms in (120, 150, 200):
    a = T(f"speed{ms}", S); a["interval_ms"] = ms; b = noise(f"speed{ms}-noisy", base[1], 101, 0.28, 0.22); b["interval_ms"] = ms; sp += [a, b]
w("speed", sp)
# look: screenshots of the bar, the underline, Backspace, a tapped word, a later change to an earlier word
def sh(n): return [["wait:0.6", 0, 0], ["shot:" + n, 0, 0]]
sp1 = [["space", 0, 0]]; bs = [["delete", 0, 0]]
look = [
 {"id": "look-correct", "taps": taps("thsnkd") + sh("01-pending-before-space") + sp1 + sh("02-just-after-space") + bs + sh("03-after-one-backspace") + bs + sh("04-after-two-backspaces")},
 {"id": "look-tapword", "taps": taps("see you tomoreoe ") + sh("05-corrected-in-sentence") + [["tree", 0, 0], ["word:2", 0, 0]] + sh("06-corrected-word-tapped") + [["wait:1", 0, 0], ["shot:07-corrected-word-tapped-later", 0, 0]]},
 {"id": "look-undo-bar", "taps": taps("thsnkd") + [["wait:0.6", 0, 0], ["bar:0", 0, 0]] + sh("08-left-of-bar-tapped")},
 {"id": "look-joined", "taps": taps("ok letme") + sh("09-letme-pending") + sp1 + sh("10-letme-after") + taps("know") + sh("11-letme-next-word")},
 {"id": "look-inline", "taps": taps("happy birth") + sh("12-inline-prediction") + taps("d") + [["wait:2", 0, 0], ["shot:13-inline-prediction-2s", 0, 0]]},
 {"id": "look-earlier", "taps": taps("i want to go their ") + sh("14-earlier-word-1") + taps("house tonight ") + sh("15-earlier-word-2")},
 {"id": "look-spelling", "taps": taps("the brinkolwash is ") + sh("16-unknown-word")},
]
w("look", look)
# later: earlier words that context may change; read after_space
w("later", [T("later:" + x, x) for x in ["i will be their soon", "thr dog ran", "its a nice day", "we sre going home", "i am om my way", "come ovet for dinner", "going yo the store", "ill call you later"]])
# learn: the same unknown word many times, then the first trials again
w("learn", [T("learn-before:lerme", "lerme"), T("learn-before:brinkol", "brinkol")] + [T(f"learn-{i}", "my brinkol is here") for i in range(6)] + [T("learn-after:brinkol", "brinkol"), T("learn-after:lerme", "lerme")])
# literal check of offsets: read "log", each letter is there before the space can correct it
