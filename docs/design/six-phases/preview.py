#!/usr/bin/env python3
"""Private loopback review server for the six-phase prototype."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock
import tempfile

ROOT = Path(__file__).resolve().parent
VERSION = "pf-six-20261217-r1"
API = f"/feedback/{VERSION}"
KEYS = {f"{layout}-{surface}-{step}" for layout in ("recovery", "inbox")
        for surface in ("phone", "mac") for step in range(6)}
TITLES = ["Write", "Recover", "Snippets", "Insights", "Meetings", "Share"]


def load(path):
    return json.loads(path.read_text()) if path.exists() else {
        "version": VERSION, "revision": 0, "entries": {}}


def save(path, record):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as f:
        temp = Path(f.name)
        try:
            json.dump(record, f, indent=2)
            f.flush()
            os.fsync(f.fileno())
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)


def valid(entries):
    return isinstance(entries, dict) and set(entries) <= KEYS and all(
        isinstance(e, dict) and set(e) == {"title", "decision", "note"}
        and e["title"] in TITLES and e["decision"] in ("Pending", "Approve", "Adjust", "Skip")
        and isinstance(e["note"], str) and len(e["note"]) <= 1800
        for e in entries.values())


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def permitted(self):
        return (self.headers.get("Host") == self.server.authority
                and self.headers.get("Origin") in (None, "http://" + self.server.authority)
                and self.headers.get("Sec-Fetch-Site") in (None, "none", "same-origin"))

    def reply(self, code, data=b"", content_type="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", self.server.csp)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if not self.permitted():
            return self.reply(403)
        if self.path == "/":
            return self.reply(200, self.server.html, "text/html; charset=utf-8")
        if self.path == API:
            with self.server.lock:
                return self.reply(200, json.dumps(load(self.server.store)).encode())
        return self.reply(404)

    def do_PUT(self):
        if (not self.permitted() or self.path != API
                or self.headers.get("Origin") != "http://" + self.server.authority
                or self.headers.get("X-Personal-Flow-Review") != "1"
                or self.headers.get_content_type() != "application/json"):
            return self.reply(403)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 65536:
                raise ValueError()
            body = json.loads(self.rfile.read(size))
            if (not isinstance(body, dict) or set(body) != {"version", "revision", "entries"}
                    or body["version"] != VERSION or type(body["revision"]) is not int
                    or not valid(body["entries"])):
                raise ValueError()
        except (ValueError, UnicodeError):
            return self.reply(400)
        with self.server.lock:
            if load(self.server.store)["revision"] != body["revision"]:
                return self.reply(409)
            body["revision"] += 1
            save(self.server.store, body)
        return self.reply(200, json.dumps(body).encode())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("store", type=Path, help="Existing private directory outside checkout")
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--read", action="store_true")
    args = parser.parse_args()
    directory = args.store.expanduser().resolve(strict=True)
    if (not directory.is_dir() or directory.is_relative_to(ROOT.parents[2])
            or directory.stat().st_mode & 0o077):
        parser.error("Use an owner-only directory outside the checkout.")
    store = directory / (VERSION + ".json")
    if store.is_symlink() or (store.exists() and store.stat().st_mode & 0o077):
        parser.error("Review file must be private and not a symbolic link.")
    if args.read:
        print(json.dumps(load(store), indent=2))
        return
    html = (ROOT / "index.html").read_bytes()
    script = html.split(b"<script>", 1)[1].split(b"</script>", 1)[0]
    digest = base64.b64encode(hashlib.sha256(script).digest()).decode()
    csp = ("default-src 'none'; script-src 'sha256-" + digest
           + "'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'")
    with ThreadingHTTPServer(("127.0.0.1", args.port), Handler) as server:
        server.authority = f"127.0.0.1:{server.server_port}"
        server.store, server.lock, server.html, server.csp = store, Lock(), html, csp
        print("http://" + server.authority + "/", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()
