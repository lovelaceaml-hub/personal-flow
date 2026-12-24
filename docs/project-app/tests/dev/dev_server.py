#!/usr/bin/env python3
"""Test harness server: serves the app's own files and, from a folder outside the repository, the documents
and pictures that stand in for the app's database. For pressing every control in a real browser.

  python3 docs/project-app/tests/dev/dev_server.py --data FOLDER [--port 8765]

FOLDER holds db.json ({"collection/id": document, ...}) and blobs/<id> (the pictures)."""
import argparse
import http.server
import mimetypes
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parents[1] / "app"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", required=True)
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    data = Path(args.data).resolve()

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.split("?")[0]
            if path in ("/", "/index.html"):
                target = HERE / "dev.html"
            elif path in ("/dev-shim.js", "/press-all.js"):
                target = HERE / path[1:]
            elif path.startswith("/app/"):
                target = (APP / path[5:]).resolve()
                if APP not in target.parents:
                    return self.send_error(404)
            elif path == "/__data/db.json":
                target = data / "db.json"
            elif path.startswith("/_blob/"):
                target = (data / "blobs" / path[7:]).resolve()
                if data not in target.parents:
                    return self.send_error(404)
            else:
                return self.send_error(404)
            if not target.is_file():
                return self.send_error(404)
            body = target.read_bytes()
            kind = mimetypes.guess_type(str(target))[0] or ("image/jpeg" if "/_blob/" in path else "application/octet-stream")
            self.send_response(200)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *a):
            pass

    http.server.ThreadingHTTPServer(("127.0.0.1", args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
