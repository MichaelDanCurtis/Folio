"""Independently check the files saved from the packaged picture workflow."""

import argparse
import base64
import hashlib
from io import BytesIO
import json
from pathlib import Path
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from docx import Document
from PIL import Image
from pypdf import PdfReader

from verify_native_home import LINK, check, verify_book


def sha(data):
    return hashlib.sha256(data).hexdigest()


def verify_media(archive, src, rid, expected):
    with ZipFile(archive) as package:
        check(package.testzip() is None, "ZIP integrity")
        parts = [p for p in package.namelist() if p.startswith("word/media/")]
        check(parts == [src], "one retained media part")
        check(package.read(src) == expected, "original picture bytes")
        rels = ET.fromstring(package.read("word/_rels/document.xml.rels"))
        images = [r for r in rels if r.get("Type", "").endswith("/image")]
        check(len(images) == 1 and images[0].get("Id") == rid, "image relationship ID")
        check(images[0].get("TargetMode", "Internal") == "Internal", "only embedded pictures")
        check("word/" + images[0].get("Target") == src, "relationship destination")
        ct = ET.fromstring(package.read("[Content_Types].xml"))
        check(any(c.get("Extension") == "png" and c.get("ContentType") == "image/png"
                  for c in ct), "PNG content type")


def verify_document(path, workspace, before, image):
    doc = Document(path)
    blocks = workspace["document"]["content"]
    old = before["document"]["content"]
    check("".join(r["text"] for r in old[4]["content"]) == "Site photo",
          "expected starting caption")
    check(blocks[:4] == old[:4] and blocks[5:] == old[5:], "changed neighboring prose")
    check(len(blocks) == 6, "paragraph count")
    check("baseline" not in workspace["officeDocument"], "native image storage is not a Word import")
    check([link.url for p in doc.paragraphs for link in p.hyperlinks] == [LINK], "survey link")
    expected = ["".join(r["text"] for r in p["content"]) for p in old]
    expected[4] = ""
    check([p.text for p in doc.paragraphs] == expected, "DOCX prose")
    check(doc.paragraphs[3].runs[0].bold and
          str(doc.paragraphs[3].runs[0].font.color.rgb).upper() == "B01D3E", "contract formatting")
    contents = blocks[4]["content"]
    check([n["type"] for n in contents] == ["image"], "picture replaced selection")
    attrs = contents[0]["attrs"]
    src, rid = attrs["src"], attrs["rId"]
    check(src.startswith("word/media/folio-") and src.endswith(".png"), "picture part")
    check(attrs["width"] == attrs["height"] == 256, "workspace picture size")
    check(len(doc.inline_shapes) == 1, "one inline picture")
    shape = doc.inline_shapes[0]
    check(shape.width == shape.height == 256 * 9525, "Word drawing bounds")
    inline = shape._inline
    check(inline.graphic.graphicData.pic.blipFill.blip.embed == rid, "Word image source")
    check(inline.docPr.get("descr") == attrs["alt"], "Word alt text")
    check(len(doc.paragraphs[4]._p.xpath("./w:r/w:drawing/wp:inline")) == 1, "Word placement")
    saved = base64.b64decode(
        workspace["officePackages"][workspace["officeDocument"]["packageId"]], validate=True)
    source = image.read_bytes()
    verify_media(BytesIO(saved), src, rid, source)
    verify_media(path, src, rid, source)
    return {"paragraphs": len(blocks), "part": src, "size": [attrs["width"], attrs["height"]],
            "sourceSha256": sha(source), "alt": attrs["alt"]}


def verify_pdf(path, source, title):
    pdf = PdfReader(path, strict=True)
    check(len(pdf.pages) == 1, "one report page")
    page = pdf.pages[0]
    words = " ".join(page.extract_text().split())
    for phrase in [title, "Deck costs are ready.", "Approved for distribution."]:
        check(phrase in words, f"selectable PDF text {phrase}")
    check("Site photo" not in words, "replaced caption removed")
    paints = [op for op, verb in page.get_contents().operations if verb == b"Do"]
    check(len(paints) == 1, "picture placement in PDF")
    obj = page["/Resources"]["/XObject"][paints[0][0]].get_object()
    check(obj["/Subtype"] == "/Image" and obj["/ColorSpace"] == "/DeviceRGB", "RGB image in PDF")
    expected = Image.open(source).convert("RGBA")
    size = obj["/Width"], obj["/Height"]
    check(size == expected.size, "PDF dimensions")
    rgb = Image.frombytes("RGB", size, obj.get_data())
    check("/SMask" in obj, "the transparency mask survived")
    alpha = Image.frombytes("L", size, obj["/SMask"].get_object().get_data())
    check(alpha.tobytes() == expected.getchannel("A").tobytes(), "original transparency")
    # Ignore RGB under clear pixels. Minor rounding through premultiplied RGBA
    # is expected at translucent edges, so compare the result over white.
    rgb.putalpha(alpha)
    background = Image.new("RGBA", size, "white")
    def white(img):
        return Image.alpha_composite(background, img).convert("RGB").tobytes()
    error = max(abs(a - b) for a, b in zip(white(expected), white(rgb)))
    check(error <= 2, f"visible pixel error {error}")
    return {"pages": 1, "size": size, "alpha": "matched", "maxChannelError": error}


def verify(folder, name):
    files = [folder / f"{name}.{suffix}" for suffix in ("docx", "xlsx", "folio", "pdf")]
    files.extend([folder / f"before-{name.replace(' ', '-')}.folio", folder / "Folio badge.png"])

    def hashes():
        return {path.name: sha(path.read_bytes()) for path in files}

    start = hashes()
    workspace = json.loads(files[2].read_text())
    before = json.loads(files[4].read_text())
    result = {"document": verify_document(files[0], workspace, before, files[5]),
              "workbook": verify_book(files[1], workspace), "pdf": verify_pdf(files[3], files[5], name)}
    check(start == hashes(), "the input files changed while being verified")
    return {**result, "sha256": start}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--name", default="Picture report")
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.name), indent=2))
