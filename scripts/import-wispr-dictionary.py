#!/usr/bin/env python3
"""Read-only importer for Wispr Flow's local Dictionary into Personal Flow v2.
Never modifies Wispr Flow's database and never prints personal terms to stdout.
"""
import os
import sqlite3
import time
import uuid

WISPR_DB = os.path.expanduser("~/Library/Application Support/Wispr Flow/flow.sqlite")
PF_DB = os.path.expanduser("~/.personal-flow/personal-flow.db")


def main() -> int:
    if not os.path.exists(WISPR_DB):
        print("Wispr Flow database not found; skipping import.")
        return 0
    if not os.path.exists(PF_DB):
        print("Personal Flow database not found; launch Personal Flow once first.")
        return 1

    src = sqlite3.connect(f"file:{WISPR_DB}?mode=ro&immutable=1", uri=True)
    rows = src.execute("SELECT phrase, replacement FROM Dictionary").fetchall()
    src.close()

    dst = sqlite3.connect(PF_DB)
    existing = {
        (r[0] or "").strip().lower()
        for r in dst.execute("SELECT wrong FROM vocabulary_items WHERE deleted_at IS NULL").fetchall()
    }

    now = time.time()
    imported = 0
    for phrase, replacement in rows:
        p = (phrase or "").strip()
        r = (replacement or "").strip()
        if not p:
            continue
        if r:
            wrong, correct = p, r
        else:
            wrong, correct = p.lower(), p
        key = wrong.lower()
        if key in existing:
            continue
        dst.execute(
            """
            INSERT INTO vocabulary_items (id, wrong, correct, phonetic_hint, starred, updated_at, deleted_at)
            VALUES (?, ?, ?, '', 0, ?, NULL)
            """,
            (str(uuid.uuid4()).lower(), wrong, correct, now),
        )
        existing.add(key)
        imported += 1

    dst.commit()
    total = dst.execute("SELECT COUNT(*) FROM vocabulary_items WHERE deleted_at IS NULL").fetchone()[0]
    dst.close()
    os.chmod(PF_DB, 0o600)
    print(f"Imported {imported} new dictionary entries (total: {total}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
