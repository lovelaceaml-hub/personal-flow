#!/usr/bin/env python3
"""Exercise the compiled stdio helper with an empty, random test profile."""
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import uuid


def rpc(method, params=None, number=None):
    frame = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        frame["params"] = params
    if number is not None:
        frame["id"] = number
    return json.dumps(frame)


def smoke(program):
    messages = [
        rpc("initialize", {"protocolVersion": "2025-06-18",
                           "clientInfo": {"name": "check", "version": "1"},
                           "capabilities": {}}, 1),
        rpc("notifications/initialized"),
        rpc("ping", number=2),
        rpc("tools/list", number=3),
        rpc("tools/call", {"name": "list_meetings", "arguments": {}}, 4),
        rpc("tools/call", {"name": "search_meetings",
                           "arguments": {"query": "synthetic rehearsal"}}, 5),
        rpc("tools/call", {"name": "read_meeting",
                           "arguments": {"id": str(uuid.uuid4())}}, 6),
        rpc("tools/call", {"name": "list_dictations", "arguments": {}}, 7),
        rpc("tools/call", {"name": "list_meetings",
                           "arguments": {"profile": "unknown"}}, 8),
        rpc("tools/call", {"name": "read_meeting", "arguments": {"id": "invalid"}}, 9),
    ]
    with tempfile.TemporaryDirectory() as home:
        process = subprocess.run([str(program), str(uuid.uuid4())], check=True,
                                 input="\n".join(messages) + "\n", capture_output=True, text=True,
                                 env={"HOME": home, "CFFIXED_USER_HOME": home, "PATH": os.defpath})
    replies = [json.loads(line) for line in process.stdout.splitlines()]
    assert [row.get("id") for row in replies] == list(range(1, 10))
    assert all(row["jsonrpc"] == "2.0" for row in replies)
    assert replies[0]["result"]["protocolVersion"] == "2025-06-18"
    assert set(replies[0]["result"]["capabilities"]) == {"tools"}
    assert replies[1]["result"] == {}
    assert {t["name"] for t in replies[2]["result"]["tools"]} == {
        "list_meetings", "search_meetings", "read_meeting"
    }
    for row in replies[3:5]:
        assert json.loads(row["result"]["content"][0]["text"]) == []
    assert replies[5]["result"]["isError"] is True
    assert all(row["error"]["code"] == -32602 for row in replies[6:])
    print("MCP handshake, allowed tools, empty profile and denied access passed.")


if __name__ == "__main__":
    smoke(Path(sys.argv[1]).resolve(strict=True))
