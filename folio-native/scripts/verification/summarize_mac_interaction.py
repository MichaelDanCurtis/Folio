#!/usr/bin/env python3
"""Validate a complete Mac interaction recording before reporting timings."""
import argparse
import json
import math
from pathlib import Path
import re


def require(ok, message):
    if not ok:
        raise ValueError(message)


def number(row, key):
    value = row.get(key)
    require(type(value) in (int, float) and 0 < value < math.inf, f"Invalid {key}")
    return value


def count(row, key, low, high):
    value = row.get(key)
    require(type(value) is int and low <= value <= high, f"Invalid {key}")
    return value


def metric(samples, minimum, target=None):
    if not samples:
        return {"count": 0, "minimum": minimum}
    ordered = sorted(samples)
    p95 = ordered[math.ceil(len(ordered) * 0.95) - 1]
    result = {"count": len(samples), "p95": p95, "max": ordered[-1], "minimum": minimum}
    if target is not None:
        result["target"] = target
        if len(samples) >= minimum:
            result["withinTimingBudget"] = p95 <= target
    return result


def summarize(lines):
    it = iter(lines)

    def take():
        line = next(it, None)
        require(line is not None, "Interrupted recording")
        item = json.loads(line)
        require(isinstance(item, dict), "Invalid record")
        return item

    header = take()
    count(header, "format", 1, 1)
    launches = count(header, "launches", 1, 30)
    edits = count(header, "edits", 1, 2000)
    menus = count(header, "menus", 0, 2000)
    memory = number(header, "physicalMemoryBytes")
    require(isinstance(header.get("os"), str) and header["os"], "Missing OS")
    first, blank, cold_key = [], [], []
    typing, selection, erase, opening, commands, rss = [], [], [], [], [], []
    windows = set()
    for launch in range(1, launches + 1):
        for index in range(edits):
            row = take()
            count(row, "launch", launch, launch)
            count(row, "index", index, index)
            key = number(row, "typeMs")
            selected, deleted = number(row, "selectMs"), number(row, "eraseMs")
            if index == 0:
                first.append(number(row, "launchToEditMs"))
                blank.append(number(row, "blankMs"))
                cold_key.append(key)
                require(first[-1] + 1e-6 >= blank[-1] + key, "Inconsistent launch times")
            else:
                typing.append(key)
                selection.append(selected)
                erase.append(deleted)
        for index in range(menus):
            row = take()
            count(row, "launch", launch, launch)
            count(row, "menuIndex", index, index)
            opening.append(number(row, "menuMs"))
            commands.append(number(row, "allCommandsMs"))
            require(commands[-1] >= opening[-1], "Inconsistent menu times")
        row = take()
        count(row, "launch", launch, launch)
        rss.append(number(row, "idleAfterEditBytes") / (1024 * 1024))
        windows.add((number(row, "width"), number(row, "height")))
        count(take(), "cleanQuit", launch, launch)
    footer = take()
    count(footer, "completed", launches, launches)
    hashes = footer.get("componentHashes")
    require(isinstance(hashes, list) and len(hashes) == 3 and
            all(isinstance(h, str) and re.fullmatch("[a-f0-9]{64}", h) for h in hashes),
            "Missing component fingerprints")
    require(next(it, None) is None, "Unexpected records after completion")
    require(len(windows) == 1, "Window dimensions changed between launches")
    return {
        "os": header["os"], "physicalMemoryGiB": memory / 1024**3,
        "windowPoints": list(windows.pop()), "componentHashes": hashes,
        "scope": "Observed timings only. Check hardware and cache state separately.",
        "blankMs": metric(blank, 30),
        "processToFirstEditMs": metric(first, 30, 2000),
        "firstKeystrokeMs": metric(cold_key, 30),
        "warmTypingMs": metric(typing, 1000, 50),
        "warmSelectionMs": metric(selection, 1000, 100),
        "warmEraseMs": metric(erase, 1000),
        "menuFirstInkMs": metric(opening, 1000),
        "menuAllCommandsMs": metric(commands, 1000, 100),
        "postEditIdleMiB": metric(rss, 30),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("recording", type=Path)
    args = parser.parse_args()
    try:
        with args.recording.open(encoding="utf-8") as stream:
            print(json.dumps(summarize(stream), indent=2))
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
