#!/usr/bin/env bash
# Compiles the programs many.jai compiles, with one compiler each, one after another: how the build works today. Prints the
# same lines; the last number is that compiler's peak memory in MB.
# Usage: child.sh <out folder> [rejects] <library folder>...
set -u
root=$(cd "$(dirname "$0")/../.." && pwd); out=$1; shift; mkdir -p "$out"
rejects=; [ "$1" = rejects ] && { rejects=1; shift; }

one() { # kind source exe flags...
    local kind=$1 source=$2 exe=$3 start status good; shift 3
    start=$(date +%s%N)
    python3 "$root/tests/build_inproc/rss.py" "$out/mem" jaic "$@" > "$out/log" 2>&1; status=$?
    good=$([ $status = 0 ] && echo ok || echo FAILED)
    [ "$kind" = reject ] && good=$([ $status = 1 ] && echo ok || echo FAILED)
    echo "$good $kind $source $(( ($(date +%s%N) - start) / 1000000 )) $(( $(cat "$out/mem") / 1024 ))"
    [ "$good" = ok ] || head -20 "$out/log" >&2
}

for lib in "$@"; do
    home=$lib; while [ ! -f "$root/$home/jacket.toml" ]; do home=$(dirname "$home"); done
    dirs=(); for p in $(sed -n 's/^import-path *= *\[\(.*\)\].*/\1/p' "$root/$home/jacket.toml" | tr -d '",'); do dirs+=(-import_dir "$root/$home/$p"); done
    name=$out/$(echo "$lib" | tr / _)
    tests=$(grep -L 'main ::' "$root/$lib"/tests/*.jai 2>/dev/null)
    if [ -n "$tests" ]; then
        for f in $tests; do echo "#load \"$f\";"; done > "${name}_tests.jai"
        one test "$root/$lib/tests" "${name}_test_all.bin" "${name}_tests.jai" "${dirs[@]}" -exe "${name}_test_all.bin" +Extensions/Testing/Discovery
    fi
    for f in $(grep -l 'main ::' "$root/$lib"/examples/*.jai 2>/dev/null); do
        exe=${name}_example_$(basename "$f" .jai).bin
        one example "$f" "$exe" "$f" "${dirs[@]}" -exe "$exe"
    done
    if [ -n "$rejects" ]; then for f in "$root/$lib"/tests/compile_fail/*.jai; do [ -f "$f" ] && one reject "$f" - "$f" "${dirs[@]}" -check; done; fi
done
