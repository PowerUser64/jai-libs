#!/usr/bin/env python3
"""Checks that every change to upstream's files says "jai-libs", so that each can be found, and offered to the author. CI runs it.

    python3 tools/check_marks.py               # in a clone with its history: exit code 1 if anything has no mark
    python3 tools/check_marks.py --self-test   # whether this finds what it should

In upstream/, beside the files that upstream has:
  - a line that's new or changed says jai-libs, or is between a line with "jai-libs {" and one with "jai-libs }". Empty lines needn't.
  - where lines are gone, there's such a line in their place.
  - every file of upstream is there, under its name.
  - a file that upstream doesn't have says jai-libs in its first line.
"""
import difflib
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
# The files of rluba/uniform at 9059cd1 that we use, unchanged, as git names that folder in this repository's history.
UNCHANGED = 'ad07a40439a22b0e51af42a9880c15222dbb56d9'


def marked_lines(lines):
    """Which lines have a mark or are in a marked region, and what's wrong with the regions."""
    marked, problems, opened = [], [], 0
    for number, line in enumerate(lines, 1):
        if 'jai-libs {' in line:
            if opened: problems.append((number, 'a region within the one from line %d' % opened))
            opened = number
        marked.append(bool(opened) or 'jai-libs' in line)
        if 'jai-libs }' in line:
            if not opened: problems.append((number, 'the end of a region that has no start'))
            opened = 0
    if opened: problems.append((opened, 'a region without an end'))
    return marked, problems


def check(before, now):
    """Takes {name: text} for both. Returns how many places differ, and a line of text for each problem."""
    changes, problems = 0, []
    for name in sorted(before.keys() - now.keys()): problems.append('%s: gone, or under another name' % name)
    for name in sorted(now.keys() - before.keys()):
        if 'jai-libs' not in now[name].split('\n', 1)[0]: problems.append("%s:1: upstream doesn't have this file, and its first line doesn't say jai-libs" % name)
    for name in sorted(before.keys() & now.keys()):
        old, new = before[name].split('\n'), now[name].split('\n')
        marked, wrong = marked_lines(new)
        problems += ['%s:%d: %s' % (name, number, what) for number, what in wrong]
        for kind, _, _, start, end in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
            if kind == 'equal': continue
            changes += 1
            for i in range(start, end):
                if new[i].strip() and not marked[i]: problems.append('%s:%d: %s' % (name, i + 1, new[i].strip()))
            # Lines are gone. If nothing, or only empty lines, took their place, the mark may be on a line beside it.
            if kind != 'insert' and not any(new[i].strip() for i in range(start, end)):
                beside = [i for i in (start - 1, end) if 0 <= i < len(new)]
                if not any(marked[i] for i in beside): problems.append('%s:%d: lines of upstream are gone here' % (name, start + 1))
    return changes, problems


def self_test():
    base = {'a.jai': 'one\ntwo\nthree\nfour\n', 'b.jai': 'b\n'}
    cases = [  # what a.jai becomes, or the whole folder, and how many problems that has
        ('one\ntwo\nthree\nfour\n', 0),
        ('one\n2 // jai-libs\nthree\nfour\n', 0),
        ('one\n2\nthree\nfour\n', 1),
        ('one\n2 // jai-libs\n3\nfour\n', 1),  # beside one that's marked
        ('one\nnew\n2 // jai-libs\nthree\nfour\n', 1),
        ('one\n// jai-libs {\nnew\n\nnew\n// jai-libs }\ntwo\nthree\nfour\n', 0),
        ('one\n// jai-libs {\nnew\n// jai-libs }\nnew\ntwo\nthree\nfour\n', 1),
        ('one\n// jai-libs {\nnew\ntwo\nthree\nfour\n', 1),  # never ends
        ('one\nnew // jai-libs }\ntwo\nthree\nfour\n', 1),
        ('one\nthree\nfour\n', 1),  # a line is gone
        ('one\n// jai-libs: two was here\nthree\nfour\n', 0),
        ('one\n\ntwo\nthree\nfour\n', 0),
        ({'a.jai': base['a.jai']}, 1),  # a file is gone
        ({'a.jai': base['a.jai'], 'c.jai': 'b\n'}, 2),  # renamed
        ({**base, 'c.jai': 'ours\n'}, 1),
        ({**base, 'c.jai': '// jai-libs: ours\nx\n'}, 0),
        ({**base, 'c.jai': 'ours\n// jai-libs\n'}, 1),
    ]
    wrong = 0
    for now, expected in cases:
        folder = now if isinstance(now, dict) else {**base, 'a.jai': now}
        problems = check(base, folder)[1]
        if len(problems) != expected:
            wrong += 1
            print('self-test: %r has %d problems, not %d: %s' % (now, len(problems), expected, problems))
    print('self-test: %d cases, %d wrong' % (len(cases), wrong))
    return wrong


def git(*arguments):
    return subprocess.run(['git', '-C', str(HERE), *arguments], check=True, capture_output=True).stdout.decode('utf-8')


def main():
    if sys.argv[1:] == ['--self-test']: return self_test()
    before = {name: git('cat-file', 'blob', UNCHANGED + ':' + name) for name in git('ls-tree', '--full-tree', '-r', '--name-only', UNCHANGED).split('\n') if name}
    folder = HERE / 'upstream'
    now = {path.relative_to(folder).as_posix(): path.read_bytes().decode('utf-8') for path in folder.rglob('*') if path.is_file()}
    changes, problems = check(before, now)
    for problem in problems: print('libs/uniform/upstream/' + problem)
    print('%d files of upstream, %d changes, %d problems' % (len(before), changes, len(problems)))
    return len(problems) + (changes == 0)


sys.exit(1 if main() else 0)
