#!/usr/bin/env python3
"""Serve the versioned review and private feedback on IPv4 loopback only."""

import argparse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock
import json
import os
from pathlib import Path
import tempfile

ROOT = Path(__file__).resolve().parent
VERSION = "pf-ios-20261216-r1"
API = f"/feedback/{VERSION}"
ITEMS = {"direction", "mic", "keyboard", "app", "icon"}
STATUSES = {"approved", "adjust", "skipped", "reopened"}
EVIDENCE = (
    "after-app.png",
    "after-compact.png",
    "after-dark.png",
    "after-family.png",
    "after-geardark.png",
    "after-icon.png",
    "after-letters.png",
    "after-live.png",
    "after-on-stop.png",
    "after-settings.png",
    "after-themes.png",
    "after-wide.png",
    "before-app.png",
    "before-compact.png",
    "before-dark.png",
    "before-geardark.png",
    "before-letters.png",
    "before-live.png",
    "before-settings.png",
    "duo-baseline.png",
)
ASSETS = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/review.js": ("review.js", "text/javascript; charset=utf-8"),
    "/review.css": ("review.css", "text/css; charset=utf-8"),
    **{f"/evidence/{image}": (f"evidence/{image}", "image/png") for image in EVIDENCE},
}
CSP = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"


def load_record(path):
    if path.exists():
        return json.loads(path.read_text())
    return {"version": VERSION, "revision": 0, "entries": {}}


def save_record(path, record):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as out:
        temp = Path(out.name)
        try:
            json.dump(record, out, indent=2)
            out.flush()
            os.fsync(out.fileno())
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def valid_entry(entry):
    if not isinstance(entry, dict) or set(entry) != {"status", "note", "choice", "updated"}:
        return False
    if not all(isinstance(value, str) for value in entry.values()):
        return False
    return (
        entry["status"] in STATUSES and len(entry["note"]) <= 1800
        and entry["choice"] in {"", "wave", "deck"} and len(entry["updated"]) <= 32
    )


class ReviewHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def permitted(self):
        return (
            self.headers.get("Host") == self.server.authority
            and self.headers.get("Origin") in (None, f"http://{self.server.authority}")
            and self.headers.get("Sec-Fetch-Site") in (None, "none", "same-origin")
        )

    def respond(self, status, data=b"", content_type="application/json; charset=utf-8"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", CSP)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if not self.permitted():
            return self.respond(HTTPStatus.FORBIDDEN)
        if self.path == API:
            return self.respond(HTTPStatus.OK, json.dumps(load_record(self.server.feedback)).encode())
        asset = ASSETS.get(self.path)
        if asset:
            file, media_type = asset
            path = ROOT / file
            if path.is_file() and path.resolve().is_relative_to(ROOT):
                return self.respond(HTTPStatus.OK, path.read_bytes(), media_type)
        return self.respond(HTTPStatus.NOT_FOUND)

    def do_PUT(self):
        if (not self.permitted() or self.headers.get("Origin") != f"http://{self.server.authority}"
                or self.headers.get("X-Personal-Flow-Review") != "1"
                or self.headers.get_content_type() != "application/json"):
            return self.respond(HTTPStatus.FORBIDDEN)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 65536 or self.path != API:
                raise ValueError()
            body = json.loads(self.rfile.read(size))
            if not isinstance(body, dict) or set(body) != {"version", "revision", "entries"}:
                raise ValueError()
            entries = body["entries"]
            if (body["version"] != VERSION or type(body["revision"]) is not int
                    or not isinstance(entries, dict) or not set(entries) <= ITEMS
                    or not all(valid_entry(entry) for entry in entries.values())):
                raise ValueError()
        except (ValueError, UnicodeError):
            return self.respond(HTTPStatus.BAD_REQUEST)
        with self.server.feedback_lock:
            current = load_record(self.server.feedback)
            if body["revision"] != current["revision"]:
                return self.respond(HTTPStatus.CONFLICT, json.dumps(current).encode())
            body["revision"] += 1
            save_record(self.server.feedback, body)
        return self.respond(HTTPStatus.OK, json.dumps(body).encode())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("store", type=Path, help="Existing private directory outside the source checkout")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--read", action="store_true", help="Print the persisted record and exit")
    args = parser.parse_args()
    directory = args.store.expanduser().resolve(strict=True)
    if not directory.is_dir() or directory.is_relative_to(ROOT.parents[2]) or directory.stat().st_mode & 0o077:
        parser.error("Use an existing owner-only directory outside the checkout (chmod 700).")
    feedback = directory / f"{VERSION}.json"
    if feedback.is_symlink() or (feedback.exists() and feedback.stat().st_mode & 0o077):
        parser.error("The review file must be private and must not be a symbolic link.")
    if args.read:
        print(json.dumps(load_record(feedback), indent=2))
        return
    with ThreadingHTTPServer(("127.0.0.1", args.port), ReviewHandler) as server:
        server.feedback_lock = Lock()
        server.feedback = feedback
        server.authority = f"127.0.0.1:{server.server_port}"
        print(f"http://{server.authority}/", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
