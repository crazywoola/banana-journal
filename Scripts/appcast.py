"""Build a single-release Sparkle feed for GitHub's latest/download redirect.

Run via release-mac.sh appcast after notarization. Only Sparkle tools talk to
Keychain. Never accept a secret or a signing identity via an appcast file.
"""
import email.utils
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

RELEASES = "https://github.com/crazywoola/banana-journal/releases"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def make_feed(dmg, build, minimum, signature, notes):
    match = re.fullmatch(r"BananaJournal-(\d+\.\d+\.\d+)-universal\.dmg", dmg.name)
    if not match or not build.isdecimal() or not re.fullmatch(r"\d+(\.\d+){1,2}", minimum):
        raise SystemExit("Unexpected version, build or deployment target")
    version = match[1]
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "蕉记 · Banana Journal"
    ET.SubElement(channel, "link").text = RELEASES
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "蕉记 " + version
    ET.SubElement(item, "pubDate").text = email.utils.formatdate(usegmt=True)
    ET.SubElement(item, "link").text = f"{RELEASES}/tag/v{version}"
    ns = "{" + SPARKLE + "}"
    ET.SubElement(item, ns + "version").text = build
    ET.SubElement(item, ns + "shortVersionString").text = version
    ET.SubElement(item, ns + "minimumSystemVersion").text = minimum
    if notes:
        ET.SubElement(item, "description", {ns + "format": "plain-text"}).text = notes
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/v{version}/{dmg.name}",
        "type": "application/octet-stream",
        "length": str(dmg.stat().st_size),
        ns + "edSignature": signature,
    })
    return ET.ElementTree(rss)


def main():
    name, build, minimum, tools, account, notes = sys.argv[1:]
    dmg, tools = Path(name), Path(tools)
    config = plistlib.loads(Path("Config/Mac.plist").read_bytes())
    pubkey = subprocess.check_output(
        [tools / "generate_keys", "--account", account, "-p"], text=True).strip()
    if not pubkey or config.get("SUPublicEDKey") != pubkey:
        raise SystemExit("Sparkle signing key does not match the shipped public key")
    if config.get("SUFeedURL") != RELEASES + "/latest/download/appcast.xml":
        raise SystemExit("Unexpected update feed location")
    sign = [tools / "sign_update", "--account", account]
    signature = subprocess.check_output(sign + ["-p", dmg], text=True).strip()
    subprocess.run(sign + ["--verify", dmg, signature], check=True)
    tree = make_feed(dmg, build, minimum, signature,
                     Path(notes).read_text(encoding="utf-8").strip() if notes else "")
    with TemporaryDirectory(dir=dmg.parent) as scratch:
        feed = Path(scratch) / "appcast.xml"
        tree.write(feed, encoding="utf-8", xml_declaration=True)
        ET.parse(feed)
        subprocess.run(sign + [feed], check=True)
        subprocess.run(sign + ["--verify", feed], check=True)
        ET.parse(feed)
        os.replace(feed, dmg.parent / feed.name)
    print("Verified Sparkle feed and enclosure for", dmg.name)


if __name__ == "__main__":
    main()
