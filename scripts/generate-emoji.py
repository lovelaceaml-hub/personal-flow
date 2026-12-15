#!/usr/bin/env python3
"""Rebuild the offline keyboard data. Normal builds and keyboard use need no network."""
from collections import defaultdict
from hashlib import sha256
from pathlib import Path
import re
import sys
from urllib.request import urlopen
import xml.etree.ElementTree as ET

resources = Path(__file__).resolve().parents[1] / "ios/KeyboardCore/Sources/KeyboardCore/Resources"


def data(name, url, checksum):
    if len(sys.argv) > 1:
        raw = (Path(sys.argv[1]) / name).read_bytes()
    else:
        with urlopen(url, timeout=25) as response:
            raw = response.read()
    if sha256(raw).hexdigest() != checksum:
        raise ValueError(f"Unexpected {name} data. Review before updating the pinned checksum.")
    return raw.decode("utf-8")


source = data("emoji-test17.txt", "https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt",
              "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda")
english = data("cldr-en.xml", "https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/annotations/en.xml",
               "8511aadd046fdba2f0ffe590266ced8bbf48175ad139b2675d85d7141057b235")
keywords = {x.get("cp"): x.text for x in ET.fromstring(english).iter("annotation") if x.get("type") is None}
groups = ["Smileys & Emotion", "People & Body", "Animals & Nature", "Food & Drink", "Travel & Places",
          "Activities", "Objects", "Symbols", "Flags"]
originals = {}
variants = defaultdict(list)
for line in source.splitlines():
    if line.startswith("# group: "):
        group = line.split(": ", 1)[1]
    if "; fully-qualified" not in line:
        continue
    emoji, version, name = line.split("# ", 1)[1].split(" ", 2)
    modifiers = re.findall("[🏻-🏿]", emoji)
    if not modifiers:
        originals[name] = (emoji, version, groups.index(group))
        continue
    label, attributes = name.split(": ", 1)
    rest = ", ".join(part for part in attributes.split(", ") if "skin tone" not in part)
    if rest and rest != "person, person":
        label += ": " + rest
    variants[label].append((modifiers, emoji, version))

# Store literal RGI sequences, including variation selectors and two-person combinations.
# For groups with 25 variants each row of five corresponds to the first person's tone.
rows = []
assert variants.keys() <= originals.keys()
for name, (emoji, version, group) in originals.items():
    tones = variants[name]
    assert len(tones) in (0, 5, 25)
    if len(tones) == 25:
        assert len({(m[0], m[-1]) for m, _, _ in tones}) == 25
    tones.sort(key=lambda row: (row[0][0], row[0][-1]))
    terms = keywords.get(emoji.replace("\ufe0f", ""), "")
    aliases = {"😂": "lol lmao", "🤣": "lol rofl", "👍": "yes ok", "🙏": "prayer gratitude",
               "❤️": "love", "💯": "100", "🇺🇸": "usa america", "🇰🇷": "korea", "🔥": "lit"}
    tokens = dict.fromkeys(re.findall("[a-z0-9]+", (name + " " + terms + " " + aliases.get(emoji, "")).lower()))
    flag = "new" if version == "E17.0" else "tones" if any(v == "E17.0" for _, _, v in tones) else "-"
    if flag == "tones":
        assert all(v == "E17.0" for _, _, v in tones)
    rows.append("\t".join([str(group), emoji, name, " ".join(tokens), flag, " ".join(t[1] for t in tones) or "-"]))
assert len(rows) == 1914 and sum(map(len, variants.values())) == 2030
(resources / "emoji.tsv").write_text("\n".join(rows) + "\n", encoding="utf-8")
