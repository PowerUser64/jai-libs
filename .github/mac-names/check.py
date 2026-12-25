#!/usr/bin/env python3
"""Only _platforms.yml chooses macOS runners, so that a push starts no Mac by accident: python3 -I .github/mac-names/check.py. See docs/MAKING_BINDINGS.md.

It fails if another workflow names one, in a line that isn't only a comment. Some workflows always run on all five, and list them. And a few single lines are allowed,
each by its file and its exact text, once. If one of those changes or goes, change it here too, after looking at when its job runs."""
import re, sys
from pathlib import Path

LIST_THEIR_OWN = {"_platforms.yml", "platforms-check.yml", "publish-prebuilts.yml", "index.yml"}
ALLOWED = [
    # au-view-from-an-object: its `if` lets it run only where _platforms.yml chose macOS.
    ("audio-plugin.yml", "    runs-on: macos-15"),
    # cable-macos: its `if` lets it run only when somebody asks for it by hand, with cable=macos.
    ("miniaudio.yml", "        os: [macos-15, macos-15-intel]"),
]
NAMES_A_MAC = re.compile(r" *([^ #].*)?macos-15")   # a line that's only a comment can't choose a runner

def problems(workflows):
    """workflows: the text of each, by its file's name."""
    left, found = list(ALLOWED), []
    for name, text in sorted(workflows.items()):
        if name in LIST_THEIR_OWN: continue
        for number, line in enumerate(text.split("\n"), 1):
            if not NAMES_A_MAC.match(line): continue
            if (name, line) in left: left.remove((name, line))
            else: found.append(f"{name}:{number} names a macOS runner: {line.strip()}. Use _platforms.yml: see docs/MAKING_BINDINGS.md.")
    return found + [f"{name} doesn't have this line any more, so take it out of .github/mac-names/check.py: {line.strip()}" for name, line in left]

def main():
    found = problems({p.name: p.read_text(encoding="utf-8") for p in Path(__file__).resolve().parent.parent.joinpath("workflows").glob("*.yml")})
    for f in found: print(f"::error::{f}")
    if not found: print("No other workflow names a macOS runner")
    sys.exit(bool(found))

if __name__ == "__main__": main()
