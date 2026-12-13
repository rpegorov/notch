#!/usr/bin/env python3
"""Build or verify the metadata bound to one Notch GitHub release."""
import base64
from datetime import datetime, timezone
from email.utils import format_datetime
import html
from pathlib import Path
import plistlib
import sys
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
REPO = "https://github.com/rpegorov/notch"
BUNDLE = "org.rpegorov.notch"


def tag(key):
    return "{" + SPARKLE + "}" + key


def require(value, message):
    if not value:
        raise ValueError(message)


def advance(previous, build, version):
    feed = ET.parse(previous)
    old = feed.find("channel/item")
    require(old is not None, "Missing previous item")
    require(int(old.findtext(tag("version"))) < int(build), "Increase the build number")
    old_version = old.findtext(tag("shortVersionString"))
    require(tuple(map(int, old_version.split("."))) < tuple(map(int, version.split("."))), "Increase the marketing version")


def metadata(app, dmg, notes):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    cfg = plistlib.loads((Path(__file__).resolve().parents[1] / "Config/Updates.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE, "Unexpected application")
    require(all(info[k] == v for k, v in cfg.items()), "Unexpected update feed or key")
    require(info["SURequireSignedFeed"] and info["SUVerifyUpdateBeforeExtraction"], "Unsigned updates are not allowed")
    version = info["CFBundleShortVersionString"]
    require(dmg.name == "Notch-" + version + ".dmg", "Wrong disk image name")
    text = notes.read_text(encoding="utf8").strip()
    require(text, "Empty release notes")
    fields = {
        "title": "Notch " + version,
        tag("version"): info["CFBundleVersion"],
        tag("shortVersionString"): version,
        tag("minimumSystemVersion"): info["LSMinimumSystemVersion"],
        "description": "<p>" + html.escape(text).replace("\n", "<br>") + "</p>",
    }
    attrs = {"url": f"{REPO}/releases/download/v{version}/{dmg.name}",
             "length": str(dmg.stat().st_size), "type": "application/octet-stream"}
    return fields, attrs


def process(action, app, dmg, xml, notes, signature=None):
    fields, attrs = metadata(Path(app), Path(dmg), Path(notes))
    if action == "create":
        require(len(base64.b64decode(signature, validate=True)) == 64, "Invalid signature")
        root = ET.Element("rss", version="2.0")
        channel = ET.SubElement(root, "channel")
        ET.SubElement(channel, "title").text = "Notch updates"
        ET.SubElement(channel, "link").text = REPO
        ET.SubElement(channel, tag("bundleIdentifier")).text = BUNDLE
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc), usegmt=True)
        for key, value in fields.items():
            ET.SubElement(item, key).text = value
        ET.SubElement(item, "enclosure", {**attrs, tag("edSignature"): signature})
        ET.indent(root)
        ET.ElementTree(root).write(xml, encoding="utf-8", xml_declaration=True)
    elif action == "verify":
        channel = ET.parse(xml).find("channel")
        require(channel.findtext(tag("bundleIdentifier")) == BUNDLE, "Wrong feed bundle")
        require(len(channel.findall("item")) == 1, "Expected a single latest version")
        item = channel.find("item")
        for key, value in fields.items():
            require(item.findtext(key) == value, "Invalid " + key)
        attributes = item.find("enclosure").attrib.copy()
        proof = attributes.pop(tag("edSignature"))
        require(attrs == attributes, "Unexpected download URL, size or MIME type")
        require(len(base64.b64decode(proof, validate=True)) == 64, "Invalid signature")
        print(proof)
    else:
        raise ValueError("Unknown mode")


if __name__ == "__main__":
    if sys.argv[1] == "advance":
        advance(*sys.argv[2:])
    else:
        process(*sys.argv[1:])
