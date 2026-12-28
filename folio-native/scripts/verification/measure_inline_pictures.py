#!/usr/bin/env python3
"""Count Word drawings in the verified sources separately from Folio output.

Run after the ignored office_corpus test. Compares occurrences, not unique
media files. A section can reuse a header, and a page can reuse the section.
This is an inventory of source XML and decoded media, not a layout test.
"""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[2]
NS = {
    "w": "http://schemas.openxmlformats.org/wordprocessingml/2006/main",
    "wp": "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing",
    "pic": "http://schemas.openxmlformats.org/drawingml/2006/picture",
    "a": "http://schemas.openxmlformats.org/drawingml/2006/main",
    "r": "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
}
REL = "{" + NS["r"] + "}embed"
STORY = re.compile(r"word/(header|footer)\d*\.xml")
FORMATS = {"png", "jpeg", "jpg", "gif"}


def inventory(package, part):
    root = ET.fromstring(package.read(part))
    rels = "word/_rels/" + part.split("/")[-1] + ".rels"
    targets = {}
    if rels in package.namelist():
        for rel in ET.fromstring(package.read(rels)):
            if rel.get("Type", "").endswith("/image") and rel.get("TargetMode") != "External":
                targets[rel.get("Id")] = rel.get("Target", "")
    result = Counter()
    for element in root.findall(".//wp:inline", NS):
        result["inlineObjects"] += 1
        picture = element.find(".//pic:pic", NS)
        if picture is None:
            graphic = element.find(".//a:graphicData", NS)
            kind = graphic.get("uri", "").split("/")[-1].lower() if graphic is not None else ""
            result["charts" if kind in {"chart", "chartex"} else "other"] += 1
            continue
        result["pictures"] += 1
        blip = picture.find("pic:blipFill/a:blip", NS)
        if blip is None:
            blip = picture.find("{*}AlternateContent/{*}Fallback/pic:blipFill/a:blip", NS)
            if blip is not None:
                result["alternateFill"] += 1
        target = targets.get(blip.get(REL), "") if blip is not None else ""
        kind = Path(target).suffix.lower()[1:]
        result[kind or "unknown"] += 1
        if kind in FORMATS:
            result["raster"] += 1
    result["floatingObjects"] = len(root.findall(".//wp:anchor", NS))
    result["floatingPictures"] = len(root.findall(".//wp:anchor//pic:pic", NS))
    return result


def measure(folder, report, manifest):
    hashes = {r[0]: r[1] for line in manifest.read_text().splitlines()
              if line.strip() and not line.startswith("#") for r in [line.split("\t")]}
    rows = json.loads(report.read_text())
    names = [r["file"] for r in rows]
    if set(names) != set(hashes) or len(names) != len(hashes):
        raise ValueError("The report and corpus manifest do not match")
    result = {k: Counter() for k in ["files", "body", "stories", "projectedBody", "projectedStories"]}
    details = []
    for row in rows:
        name = row["file"]
        if not name.endswith(".docx"):
            continue
        if row.get("roundTrip") != "stable":
            result["files"]["excluded"] += 1
            continue
        path = folder / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != hashes[name]:
            raise ValueError(f"Source hash mismatch for {name}")
        result["files"]["stable"] += 1
        if "previewError" in row:
            result["files"]["previewErrors"] += 1
        with zipfile.ZipFile(path) as package:
            body = inventory(package, "word/document.xml")
            stories = Counter()
            for part in package.namelist():
                if STORY.fullmatch(part):
                    stories.update(inventory(package, part))
        result["body"].update(body)
        result["stories"].update(stories)
        media = row.get("pictureDetails", [])
        if sum(d["area"] == "body" for d in media) != row["pictures"]:
            raise ValueError("Update the report with the current office_corpus test")
        projected = Counter()
        for item in media:
            group = "projectedBody" if item["area"] == "body" else "projectedStories"
            counts = result[group]
            counts["nodes"] += 1
            counts["preserved"] += int(item["preserved"])
            counts["table"] += int(item["table"])
            counts["decoded"] += int(item["decoded"])
            counts["tableDecoded"] += int(item["decoded"] and item["table"])
            projected[group] += 1
            if not item["decoded"]:
                counts["undecoded"] += 1
        if body["inlineObjects"] or stories["inlineObjects"] or media:
            details.append({"file": name, "body": body, "stories": stories, **projected})
    return {"totals": result, "details": details}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", type=Path, default=ROOT / "build/office-corpus-report.json")
    parser.add_argument("--folder", type=Path, default=ROOT / "build/office-corpus")
    parser.add_argument("--manifest", type=Path, default=ROOT / "docs/status/office-corpus.tsv")
    parser.add_argument("--json", type=Path, help="Optional output file with per-source quantities")
    args = parser.parse_args()
    data = measure(args.folder, args.report, args.manifest)
    if args.json:
        args.json.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    print(json.dumps(data["totals"], indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
