"""Which machines build-new.yml runs on, as the JSON list for its matrix.

    python3 platforms.py          from the environment: EVENT, REF and MESSAGE, the commit's message
    python3 platforms.py try      checks the choice on made-up pushes

Linux and Windows, on every push. macOS runners are few, so macOS comes only when the message of the pushed commit has a line that's exactly what WANTED is, and never on trunk.
"""
import json, os, sys

USUAL = [{"os": "ubuntu-22.04", "shell": "bash", "python": "python3"}, {"os": "ubuntu-22.04-arm", "shell": "bash", "python": "python3"}, {"os": "windows-2025", "shell": "pwsh", "python": "python"}]
MACOS = [{"os": "macos-15", "shell": "bash", "python": "python3"}, {"os": "macos-15-intel", "shell": "bash", "python": "python3"}]
WANTED = "[new build: " + "macOS too]"   # in two parts, so that a message that quotes this file doesn't ask for it

def machines(event, ref, message):
    asked = event == "push" and ref != "trunk" and WANTED in (line.strip() for line in message.splitlines())
    return USUAL + (MACOS if asked else [])

def try_it():
    wrong = []
    def check(what, got, macos):
        names = [m["os"] for m in got]
        if names != ["ubuntu-22.04", "ubuntu-22.04-arm", "windows-2025"] + (["macos-15", "macos-15-intel"] if macos else []): wrong.append((what, names))
    check("asked for", machines("push", "ci/build-switch", f"A change\n\n{WANTED}\n"), True)
    check("with Windows' line ends", machines("push", "ci/build-switch", f"A change\r\n\r\n{WANTED}\r\nmore"), True)
    check("as the first line", machines("push", "ci/build-switch", WANTED), True)
    check("not asked for", machines("push", "ci/build-switch", "A change\n\nIt's about macOS."), False)
    check("only mentioned", machines("push", "ci/build-switch", f"The line {WANTED} starts macOS"), False)
    check("written in another way", machines("push", "ci/build-switch", WANTED.lower()), False)
    check("_platforms.yml's word", machines("push", "ci/build-switch", "[all platforms]"), False)
    check("on trunk", machines("push", "trunk", WANTED), False)
    check("another event", machines("pull_request", "ci/build-switch", WANTED), False)
    check("no message", machines("push", "ci/build-switch", ""), False)
    print(f"DONE platforms: 10 checks, {len(wrong)} failed {wrong or ''}")
    return 1 if wrong else 0

if sys.argv[1:] == ["try"]: sys.exit(try_it())
print(json.dumps(machines(os.environ.get("EVENT", ""), os.environ.get("REF", ""), os.environ.get("MESSAGE", ""))))
