"""Offline regression checks for the public download paths and update metadata."""
import base64
import json
from pathlib import Path
import plistlib
import re
import tempfile
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET

from appcast import make_feed, RELEASES, SPARKLE

root = Path(__file__).resolve().parents[1]
public_site = "https://banana.verismo.work/"
mac = plistlib.loads((root / "Config/Mac.plist").read_bytes())
assert len(base64.b64decode(mac["SUPublicEDKey"], validate=True)) == 32
assert mac["SURequireSignedFeed"] and mac["SUVerifyUpdateBeforeExtraction"]
assert mac["SUEnableInstallerLauncherService"] and not mac["SUAllowsPackageUpdates"]
assert mac["SUFeedURL"] == RELEASES + "/latest/download/appcast.xml"
project = (root / "project.yml").read_text()
version = re.search(r'MARKETING_VERSION: "([0-9.]+)"', project)[1]
build = re.search(r'CURRENT_PROJECT_VERSION: (\d+)', project)[1]
minimum = re.search(r'macOS: "([0-9.]+)"', project)[1]
pin = root / "BananaJournal.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
sparkle = next(p for p in json.loads(pin.read_text())["pins"] if p["identity"] == "sparkle")
assert sparkle["location"] == "https://github.com/sparkle-project/Sparkle"
assert 'exactVersion: "' + sparkle["state"]["version"] + '"' in project
with tempfile.TemporaryDirectory() as folder:
    dmg = Path(folder) / f"BananaJournal-{version}-universal.dmg"
    dmg.write_bytes(b"test")
    notes = "Test <preview> & \u66f4\u65b0"
    feed = make_feed(dmg, build, minimum, "fixture", notes)
    item = ET.fromstring(ET.tostring(feed.getroot())).find("channel/item")
    ns = "{" + SPARKLE + "}"
    assert item.findtext(ns + "version") == build
    assert item.findtext(ns + "minimumSystemVersion") == minimum
    assert item.findtext(ns + "shortVersionString") == version
    assert item.findtext("description") == notes
    archive = item.find("enclosure")
    assert archive.get("length") == str(dmg.stat().st_size)
    assert archive.get(ns + "edSignature") == "fixture"
    url = RELEASES + f"/download/v{version}/{dmg.name}"
    assert archive.get("url") == url
    for path in ["README.md", "README.en.md", "Site/index.html"]:
        page = (root / path).read_text()
        downloads = re.findall(r'https://github\.com/[^\s")]+\.dmg', page)
        assert downloads == [url], "Update the download link in " + path
        assert set(re.findall(r'/releases/tag/v([0-9.]+)', page)) == {version}, "Update release notes in " + path
        if path == "Site/index.html":
            assert 'href="#video"' in page, "Missing film link in " + path

# Keep each language independently readable, with one path to the other edition.
for path, other, language, home in [
    ("README.md", "README.en.md", "简体中文", public_site),
    ("README.en.md", "README.md", "English", public_site + "?lang=en"),
]:
    page = (root / path).read_text()
    switch = page.splitlines()[0]
    assert f'<strong>{language}</strong>' in switch and f'href="{other}"' in switch
    links = re.findall(r'href="([^"]+)"|\]\(([^)]+)\)', page.partition("<details>")[0])
    targets = [href or markdown for href, markdown in links]
    assert home in targets and home + "#video" in targets, "Update homepage and demo links in " + path
    assert len(targets) == len(set(targets)), "Duplicate visible links in " + path
    for target in targets:
        if not target.startswith("https://"):
            assert (root / target.split("#")[0]).exists(), "Broken link in " + path

site = root / "Site"
homepage = (site / "index.html").read_text()
assert re.findall(r'<link rel="canonical" href="([^"]+)"', homepage) == [public_site]
assert f'<meta property="og:url" content="{public_site}">' in homepage
for anchor in ["updates", "video", "cards", "own-ai"]:
    assert homepage.count(f'id="{anchor}"') == 1
assert 'href="#own-ai"' in homepage and 'id="own-ai"' in homepage
assert "Journals" in homepage.split('id="own-ai"')[1].split("</details>")[0]
roam = ["almanac", "letter", "filmroll", "collections", "sketch"]
assert re.findall(r'data-roam="([a-z]+)"', homepage) == roam
for section in roam:
    assert homepage.count(f'aria-controls="preview-{section}"') == 1
    assert homepage.count(f'id="preview-{section}"') == 1
    assert homepage.count(f'aria-labelledby="tab-{section}"') == 1
    filename = f"assets/roam-{section}.webp"
    assert f'src="{filename}"' in homepage and f'href="{filename}"' in homepage
    assert (site / filename).read_bytes()[8:12] == b"WEBP", f"Missing Roam preview for {section}"
assert f'download="BananaJournal-{version}.mp4"' in homepage
papers = re.findall(r'data-paper="([a-z]+)"', homepage)
assert papers == ["hills", "apricot", "ink"]
for paper in papers:
    sample = site / f"assets/card-{paper}.webp"
    assert sample.read_bytes()[8:12] == b"WEBP", f"Missing card preview for {paper}"
for asset in re.findall(r'(?:src|href|poster)="(assets/[^"]+|[^/"]+\.(?:js|css))"', homepage):
    assert (site / asset).is_file(), "Missing homepage asset " + asset
with (site / "assets/intro-zh.mp4").open("rb") as film:
    assert film.read(12)[4:8] == b"ftyp", "Missing MP4 demo"
assert 'src="assets/intro-zh.mp4"' in homepage
assert 'poster="assets/intro-poster.webp"' in homepage
captions = [(site / f"assets/intro-{lang}.vtt").read_text() for lang in ("zh", "en")]
for lang, track in zip(("zh", "en"), captions):
    assert f'src="assets/intro-{lang}.vtt"' in homepage, "Missing subtitle track " + lang
    assert track.startswith("WEBVTT\n") and track.strip().endswith(urlsplit(public_site).hostname)
times = [re.findall(r"^.* --> .*$", track, re.MULTILINE) for track in captions]
assert times[0] and times[0] == times[1], "Keep Chinese and English video cues in sync"
print("Update metadata, release links and homepage assets verified")
