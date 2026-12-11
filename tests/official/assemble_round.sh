#!/usr/bin/env bash
# Copies the probes that ROUND.txt names, with what they need, from a commit into a new folder, with a SHA256SUMS of its own:
#
#   bash tests/official/assemble_round.sh <commit> <new folder>
#
# The driver lists every probe, so it's run with the names in ROUND.txt as its words.
set -euo pipefail
export LC_ALL=C
die() { echo "assemble_round.sh: $*" >&2; exit 1; }
[ $# -eq 2 ] || die "usage: assemble_round.sh <commit> <new folder>"
repo=$(cd "$(dirname "$0")/../.." && pwd)
commit=$(git -C "$repo" rev-parse --verify "$1^{commit}") || die "no such commit: $1"
[ ! -e "$2" ] || die "$2 exists already"
mkdir -p "$2"; to=$(cd "$2" && pwd)
show() { git -C "$repo" show "$commit:tests/official/$1"; }
take() { mkdir -p "$to/$(dirname "$1")"; show "$1" > "$to/$1"; }
for f in README.md ROUND.txt run_all.jai; do take "$f"; done
while read -r id; do
    [ -n "$id" ] || continue
    take "$id.jai"
    grep -q "add(\"$id\"" "$to/run_all.jai" || die "run_all.jai doesn't list $id"
    # Files it names in helpers/.
    for helper in $(grep -oE 'helpers/[A-Za-z0-9_/]+\.jai' "$to/$id.jai" | sort -u); do take "$helper"; done
done < "$to/ROUND.txt"
echo "$commit" > "$to/COMMIT"
(cd "$to" && find . -type f ! -name SHA256SUMS | sed 's|^\./||' | sort | xargs sha256sum > SHA256SUMS)
echo "assemble_round.sh: $(wc -l < "$to/ROUND.txt") probes, $(find "$to" -type f | wc -l) files, from $commit"
