#!/usr/bin/env bash
# Runs the steps that a library's README gives for the official Jai compiler, word for word, in an empty folder, with Jacket's jaic standing in for it under the
# name `jai`, and no other Jacket tool on the PATH. So it shows that the steps and the package are complete, not that the official compiler takes the code.
#   try.sh <README.md> <empty folder> <jaic> [<folder with the package and SHA256SUMS, for a version that isn't published>]
set -euo pipefail
readme=$(realpath "$1"); mkdir -p "$2"; work=$(realpath "$2"); jaic=$(realpath "$3"); package=${4:+$(realpath "$4")}
[ -z "$(ls -A "$work")" ] || { echo "try.sh: $work isn't empty"; exit 2; }
mkdir "$work/bin" "$work/home" "$work/project"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$jaic" > "$work/bin/jai"; chmod +x "$work/bin/jai"
sed -n '/<!-- official: these/,/<!-- official: end/p' "$readme" | awk '/^ *```sh/ {on=1; next} /^ *```/ {on=0} on' | sed 's/^ *//' > "$work/steps.sh"
[ -s "$work/steps.sh" ] || { echo "try.sh: no steps in $readme"; exit 2; }
if [ -n "$package" ]; then sed -i "s#https://github.com/PowerUser64/jai-libs/releases/download/[^/]*/#file://$package/#" "$work/steps.sh"; fi
cd "$work/project"
if env -i PATH="$work/bin:/usr/bin:/bin" sh -c 'command -v jaic || command -v jacket'; then echo "try.sh: a Jacket tool is on the PATH"; exit 2; fi
env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work/home" bash -exuo pipefail "$work/steps.sh" 2>&1 | tee "$work/output.txt"
# What the README says it prints.
expected=$(sed -n '/<!-- official: these/,/<!-- official: end/s/^ *It prints `\(.*\)`\.$/\1/p' "$readme")
[ -n "$expected" ] || { echo "try.sh: the README doesn't say what it prints"; exit 2; }
grep -qxF -- "$expected" "$work/output.txt" || { echo "try.sh: FAILED: it didn't print: $expected"; exit 1; }
echo "try.sh: OK"
