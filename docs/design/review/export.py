#!/usr/bin/env python3
"""Build the self-contained review, embedding available simulator evidence."""

import argparse
from base64 import b64encode
import hashlib
import json
from pathlib import Path
import re

from preview import EVIDENCE, ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    if output.suffix.lower() != ".html" or output.is_relative_to(ROOT):
        parser.error("Choose an .html output outside the review source folder.")
    data = {}
    for name in EVIDENCE:
        image = ROOT / "evidence" / name
        if image.is_file():
            payload = image.read_bytes()
            if not payload.startswith(b"\x89PNG\r\n\x1a\n"):
                parser.error(f"{name} must be a PNG.")
            data[name] = "data:image/png;base64," + b64encode(payload).decode()
    html = (ROOT / "index.html").read_text()
    css = (ROOT / "review.css").read_text()
    script = (ROOT / "review.js").read_text()
    if re.search(r"</script", script, re.I) or re.search(r"</style", css, re.I):
        parser.error("The source contains a closing inline element.")
    script_hash = b64encode(hashlib.sha256(script.encode()).digest()).decode()
    style_hash = b64encode(hashlib.sha256(css.encode()).digest()).decode()
    policy = f"default-src 'none'; script-src 'sha256-{script_hash}'; style-src 'sha256-{style_hash}'; img-src data:; base-uri 'none'; form-action 'none'"
    html = html.replace('<html lang="en">', '<html lang="en" data-offline>')
    html = html.replace('<link rel="stylesheet" href="review.css">', f'<meta http-equiv="Content-Security-Policy" content="{policy}">\n<style>{css}</style>')
    html = html.replace('type="application/json">{}</script>', 'type="application/json">' + json.dumps(data) + '</script>')
    html = html.replace('<script src="review.js"></script>', f"<script>{script}</script>")
    with output.open("x") as file:
        file.write(html)
    print(f"{output} · embedded {len(data)}/{len(EVIDENCE)} captures")


if __name__ == "__main__":
    main()
