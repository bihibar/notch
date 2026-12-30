#!/usr/bin/env python3
"""Stands in for Claude Code in CI, where nobody is signed in."""
import json, os, subprocess, sys

config = json.loads(sys.argv[sys.argv.index("--mcp-config") + 1])["mcpServers"]["notch"]
tools = subprocess.Popen([config["command"], *config["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def call(method, **params):
    tools.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}) + "\n")
    tools.stdin.flush()
    return json.loads(tools.stdout.readline())


def emit(**event):
    print(json.dumps(event), flush=True)


call("initialize", protocolVersion="2025-06-18")
for _ in sys.stdin:
    emit(type="stream_event", event={"type": "content_block_start", "content_block": {"type": "tool_use", "name": "mcp__notch__set_timer"}})
    call("tools/call", name="set_timer", arguments={"seconds": 24, "label": "Tea"})
    reply = call("tools/call", name="set_timer", arguments={"seconds": 600, "label": "Pasta"})
    with open(os.path.expanduser("~/.notch/fake-claude.log"), "a") as log:
        log.write(json.dumps(reply) + "\n")
    emit(type="stream_event", event={"type": "content_block_start", "content_block": {"type": "text"}})
    emit(type="stream_event", event={"type": "content_block_delta", "delta": {"type": "text_delta", "text": "Your ten-minute pasta timer is running."}})
    emit(type="result", is_error=False, result="")
