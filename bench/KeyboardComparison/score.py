"""Score only matched synthetic keyboard trials from the XCUITest run."""
import json
import sys
from pathlib import Path

def normalized(text):
    return text.strip().lower().replace("’", "'")

def compare(rows):
    scores = {"Apple": {}, "Flow": {}}
    for row in rows:
        key = (row["mode"], row["input"], row["expected"])
        table = scores[row["engine"]]
        if key in table:
            raise ValueError(f"Duplicate trial {key}")
        table[key] = normalized(row["actual"])
    if scores["Apple"].keys() != scores["Flow"].keys():
        raise ValueError("Keyboards received different cases")
    valid = True
    required_counts = {"tap": 30, "keep": 12, "swipe": 30, "swipe-offset": 30, "tap-extra": 12, "swipe-curve": 12}
    if {k[0] for k in scores["Apple"]} != required_counts.keys():
        raise ValueError("Unexpected or missing keyboard test block")
    for mode, required in required_counts.items():
        group = [k for k in scores["Apple"] if k[0] == mode]
        if len(group) != required:
            raise ValueError(f"Incomplete {mode} block")
        for keyboard, results in scores.items():
            correct = sum(results[k] == k[2] for k in group)
            print(f"PF_SCORE {mode} {keyboard} {correct}/{len(group)}")
            if mode in ("swipe", "swipe-offset"):
                for size, count in [("word", 24), ("phrase", 6)]:
                    subset = [k for k in group if (" " in k[1]) == (size == "phrase")]
                    if len(subset) != count:
                        raise ValueError(f"Unexpected {size} count for {mode}")
                    matched = sum(results[k] == k[2] for k in subset)
                    print(f"PF_DETAIL {mode} {size} {keyboard} {matched}/{count}")
            if mode == "tap" and not any(results[k] == k[2] and " " not in k[1] and " " not in k[2] for k in group):
                print(f"No evidence of automatic spelling corrections for {keyboard}")
                valid = False
            if mode == "swipe" and not any(len(results[k]) > 2 and results[k] == k[2] for k in group):
                print(f"No evidence of gesture recognition for {keyboard}")
                valid = False
            if mode == "keep" and correct < 6:
                print(f"Check tap routing for {keyboard}")
                valid = False
    if not valid:
        raise ValueError("Input validation failed")

if __name__ == "__main__":
    rows = []
    if len(sys.argv) > 2:
        for attachment in Path(sys.argv[2]).glob("*.json"):
            data = json.loads(attachment.read_text())
            if isinstance(data, list) and data and isinstance(data[0], dict) and "engine" in data[0]:
                rows.extend(data)
    if not rows:
        for line in Path(sys.argv[1]).read_text().splitlines():
            if "PF_RESULT {" in line:
                rows.append(json.JSONDecoder().raw_decode(line.split("PF_RESULT ", 1)[1])[0])
    else:
        for row in rows:
            print("PF_ATTACHMENT", json.dumps(row))
    compare(rows)
