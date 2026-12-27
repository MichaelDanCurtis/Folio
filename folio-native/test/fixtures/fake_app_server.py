#!/usr/bin/env python3
"""Deterministic stdio peer for assistant transport tests. No network or user files."""
import json
from pathlib import Path
import sys

journal = Path("events.jsonl")
mode = Path("mode")
number = 0
turn = thread = ""


def record(event):
    with journal.open("a") as output:
        output.write(json.dumps(event) + "\n")


def send(**packet):
    print(json.dumps(packet), flush=True)


def notice(method, **data):
    send(method=method, params={"threadId": thread, **data})


def delta(text, request=None):
    notice("item/agentMessage/delta", turnId=request or turn, itemId=turn, delta=text)


def complete(status="completed"):
    notice("turn/completed", turn={"id": turn, "status": status})


def call(identifier, name="read_workspace", **extra):
    send(id=identifier, method="item/tool/call", params={
        "threadId": thread, "turnId": turn, "callId": identifier,
        "namespace": None, "tool": name, "arguments": {}, **extra,
    })


record({"started": True, "options": sys.argv[1:]})
for line in sys.stdin:
    request = json.loads(line)
    method = request.get("method")
    behavior = mode.read_text()
    identifier = request.get("id")
    params = request.get("params", {})
    if not method:
        result = request.get("result", {})
        record({"reply": identifier, "accepted": result.get("success"),
                "decision": result.get("decision")})
        if identifier == "allowed":
            delta("After read")
            complete()
        continue
    record({"method": method})
    if method == "initialized":
        continue
    if method == "account/read":
        account = None if behavior == "anonymous" else {"type": "chatgpt"}
        send(id=identifier, result={"account": account})
        continue
    if method == "thread/start":
        if behavior == "startup":
            continue
        if behavior == "reject":
            send(id=identifier, error={"message": "PRIVATE server error"})
            continue
        number += 1
        thread = f"thread-{number}"
        record({"thread": thread, "tools": [item["name"] for item in params["dynamicTools"]]})
        send(id=identifier, result={"thread": {"id": thread}})
        continue
    if method == "turn/interrupt":
        record({"interrupt": params})
        delta("Late stream")
        call("too-late")
        complete("interrupted")
        if behavior != "ignored-interrupt":
            send(id=identifier, result={})
        continue
    if method != "turn/start":
        send(id=identifier, result={})
        continue
    turn = f"turn-{identifier}"
    record({"turn": turn, "threadId": params["threadId"]})
    if behavior == "invalid":
        print("PRIVATE bad packet", flush=True)
        continue
    if behavior == "hang":
        continue
    notice("turn/started", turn={"id": turn})
    if behavior == "early":
        delta("This arrived ")
        delta("first")
        complete()
    send(id=identifier, result={"turn": {"id": turn}})
    if behavior == "early":
        continue
    if behavior == "lost":
        delta("Part one")
        sys.exit(8)
    if behavior == "failed":
        notice("turn/completed", turn={"id": turn, "status": "failed",
                                       "error": {"message": "PRIVATE server details"}})
        continue
    if behavior in ("waiting", "ignored-interrupt"):
        delta("Waiting")
        continue
    if behavior == "tools":
        call("other-thread", threadId="another")
        call("other-turn", turnId="old")
        call("invalid-tool", "open_file")
        call("range", "read_range", arguments={"sheetId": "budget", "range": "A1"})
        call("wrong-argument", arguments={"private": True})
        send(id="approve", method="item/commandExecution/requestApproval", params={})
        call("allowed")
        continue
    if behavior == "pending-tool":
        call("pending")
        continue
    delta("Stray", request="old")
    notice("turn/completed", turn={"id": "old", "status": "completed"})
    delta("All ")
    delta("done")
    complete()
