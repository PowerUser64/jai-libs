#!/usr/bin/env python3
"""For maintainers: lists every change to upstream's files that has no "jai-libs" beside it. Needs the history, so a full clone.

    python3 tools/check_marks.py
"""
import re
import subprocess
import sys
from pathlib import Path

here = Path(__file__).resolve().parent.parent


def git(*arguments):
    return subprocess.run(['git', '-C', str(here), *arguments], check=True, capture_output=True, text=True).stdout


unchanged = git('log', '--format=%H', '--diff-filter=A', '--', 'upstream/nfa.jai').split()[-1]
# Files that upstream doesn't have are ours from end to end, and say so at their top.
changes = git('diff', '-U0', '--diff-filter=M', unchanged, '--', 'upstream')
name, count, unmarked = '', 0, 0
for part in re.split(r'(?m)^(?=diff --git|@@ )', changes):
    if part.startswith('diff'): name = part.split()[3]
    if not part.startswith('@@'): continue
    count += 1
    if 'jai-libs' in part.split('\n', 1)[1]: continue
    unmarked += 1
    print(name, part)
print(count, 'changes,', unmarked, 'without a mark')
sys.exit(unmarked != 0 or count == 0)
