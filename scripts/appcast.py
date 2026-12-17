#!/usr/bin/env python3
"""Writes eKarta's Sparkle appcast: the new release first, then earlier items from the live feed.

Earlier <item> blocks are copied verbatim (an item with the same version is replaced).
Release notes are a small Markdown subset (paragraphs, "- " bullets, `## ` headings and
**bold**) turned into HTML for Sparkle's update window.
"""
import argparse
import html
import re
from email.utils import formatdate
from pathlib import Path

MIN_SYSTEM = "13.0"  # deploymentTarget u project.yml


def inline(text: str) -> str:
    """Escape one line of notes, then turn **bold** into <b>bold</b>."""
    return re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", html.escape(text))


def notes_html(markdown: str) -> str:
    out, bullets = [], []

    def flush():
        if bullets:
            out.append("<ul>" + "".join(f"<li>{b}</li>" for b in bullets) + "</ul>")
            bullets.clear()

    for line in markdown.splitlines():
        line = line.rstrip()
        if line.startswith("- "):
            bullets.append(inline(line[2:]))
            continue
        flush()
        if line.startswith("#"):
            out.append(f"<h3>{inline(line.lstrip('#').strip())}</h3>")
        elif line:
            out.append(f"<p>{inline(line)}</p>")
    flush()
    return "".join(out)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", required=True)
    ap.add_argument("--url", required=True)
    ap.add_argument("--sig-attrs", required=True, help='sign_update output: sparkle:edSignature="…" length="…"')
    ap.add_argument("--notes", required=True, type=Path)
    ap.add_argument("--existing", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    a = ap.parse_args()

    if not re.fullmatch(r'\s*sparkle:edSignature="[A-Za-z0-9+/=]+"\s+length="\d+"\s*', a.sig_attrs):
        raise SystemExit(f"unexpected sign_update output: {a.sig_attrs!r}")

    existing = a.existing.read_text(encoding="utf-8") if a.existing.exists() else ""
    old_items = [
        item for item in re.findall(r"<item>.*?</item>", existing, flags=re.S)
        if f"<sparkle:version>{a.version}</sparkle:version>" not in item
    ]

    v = html.escape(a.version)
    item = f"""<item>
      <title>eKarta {v}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{v}</sparkle:version>
      <sparkle:shortVersionString>{v}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{MIN_SYSTEM}</sparkle:minimumSystemVersion>
      <description><![CDATA[{notes_html(a.notes.read_text(encoding="utf-8"))}]]></description>
      <enclosure url="{html.escape(a.url)}" type="application/octet-stream" {a.sig_attrs.strip()}/>
    </item>"""

    items = "\n    ".join([item, *old_items])
    feed = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>eKarta</title>
    <language>sr</language>
    {items}
  </channel>
</rss>
"""
    a.out.write_text(feed, encoding="utf-8")


if __name__ == "__main__":
    main()
