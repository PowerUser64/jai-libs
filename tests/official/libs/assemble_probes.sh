#!/usr/bin/env bash
# Puts together the probes that go with the kit, from one commit of this repository:
#
#   bash tests/official/libs/assemble_probes.sh <commit> <new folder>
#
# The probes are tests/official/nan_*.jai and what they load. The driver is the project's own, from the branch that has every probe (pinned
# below), with these added to its list. The same commit gives the same files.
set -euo pipefail
export LC_ALL=C
die() { echo "assemble_probes.sh: $*" >&2; exit 1; }
[ $# -eq 2 ] || die "usage: assemble_probes.sh <commit> <new folder>"
driver_commit=cf45446e30dffa9c9fee79cd8730d305cb2b88f7   # ci/build-inproc, round 7's probes
repo=$(cd "$(dirname "$0")/../../.." && pwd)
commit=$(git -C "$repo" rev-parse --verify "$1^{commit}") || die "no such commit: $1"
[ ! -e "$2" ] || die "$2 exists already"
mkdir -p "$2/helpers"; to=$(cd "$2" && pwd)

names=$(git -C "$repo" ls-tree --name-only "$commit" tests/official/ | sed -n 's|^tests/official/\(nan_[a-z0-9_]*\)\.jai$|\1|p')
[ -n "$names" ] || die "no nan_* probes in $commit"
git -C "$repo" show "$commit:tests/official/helpers/nan.jai" > "$to/helpers/nan.jai"
git -C "$repo" show "$driver_commit:tests/official/run_all.jai" > "$to/driver.part"
added=""
for name in $names; do
    git -C "$repo" show "$commit:tests/official/$name.jai" > "$to/$name.jai"
    added="$added    add(\"$name\");\n"
done
awk -v added="$added" '{ print } /^    add\("print_percent"\);$/ { printf "    // Round 8: is NaN unequal to itself?\n%s", added; n++ } END { exit n != 1 }' "$to/driver.part" > "$to/run_all.jai" ||
    die "the driver's list isn't as expected"
command rm "$to/driver.part"
echo "$names" > "$to/ROUND.txt"
echo "$commit" > "$to/COMMIT"
{
    echo "# The probes of this round"; echo
    echo "Each is a small program that asks one question, in its first line, and prints one line, \`PASS\` or \`FAIL\`, with the value's bits and what each"
    echo "comparison of it with itself gave. Together they say where a NaN stops being unequal to itself: in the comparison, in a constant, or in C."; echo
    for name in $names; do echo "- \`$name\`: $(sed -n '1s|^// Question: ||p' "$to/$name.jai")"; done
} > "$to/README.md"
(cd "$to" && find . -type f ! -name SHA256SUMS | sed 's|^\./||' | sort | xargs sha256sum > SHA256SUMS)
echo "assemble_probes.sh: $(wc -l < "$to/ROUND.txt") probes, $(find "$to" -type f | wc -l) files, from $commit"
