#!/usr/bin/env bash
# Do packages fit together? Runs tests/packages/fit.jai for each package of a folder from fetch_platform.py and each target, one after another:
#     packages_fit.sh <folder with the packages> <new folder> [<library>|<library>:<target>,...]
# It fails if one doesn't fit, and also if one gives no result, as when the compiler was killed, crashed or took too long. With a list, exactly those must not fit: a library on
# at least one target, or for exactly that target, which is how CI tries this on packages known not to. One that's named and fits is an error, and so is one that isn't here.
# That's for a change that the packages which need this one have to follow: see docs/MAKING_BINDINGS.md. No result is a failure then too. Each is a run of the compiler of its own because it gives no memory back: see fit.jai.
set -euo pipefail
[ $# = 2 ] || [ $# = 3 ] || { echo "usage: packages_fit.sh <packages> <new folder> [<library>|<library>:<target>,...]"; exit 2; }
packages=$(realpath "$1"); expected=${3:-}
[ -f "$packages/libraries.txt" ] || { echo "::error::no libraries.txt in $packages"; exit 1; }
[ ! -e "$2" ] || { echo "::error::$2 is there already, and what's in it could be taken for a package"; exit 1; }
program=$(realpath "$(dirname "${BASH_SOURCE[0]}")/../../tests/packages/fit.jai")
mkdir -p "$2/modules" "$2/written" "$2/logs"
work=$(realpath "$2")
TARGETS="linux-x64 linux-arm64 macos-arm64 macos-x64 windows-x64"
names=()
while read -r name file _; do
  tar -xzf "$packages/$file" -C "$work/modules"
  names+=("$name")
done < "$packages/libraries.txt"
if [ ${#names[@]} = 0 ]; then
  [ -z "$expected" ] || { echo "::error::no packages, so nothing can fail as it should"; exit 1; }
  echo "It needs no other package, and none needs it: nothing to check"
  exit 0
fi

unfit=() none=() results=0
for name in "${names[@]}"; do
  for target in $TARGETS; do
    log="$work/logs/$name-$target"
    start=$SECONDS code=0
    timeout -k 10 600 jaic "$program" - "$work/modules" "$name" "$target" "$work/written" > "$log" 2>&1 < /dev/null || code=$?
    # Only both together are a result: the line is the last thing that fit.jai does, and the compiler's exit code is 0 only without an error.
    result=$(grep -E "^RESULT (fits|doesn't fit) $name $target [1-9][0-9]* programs$" "$log" || true)
    case "$code/$result" in
      "0/RESULT fits "*) say=ok ;;
      "1/RESULT doesn't fit "*) say=FAIL; unfit+=("$name:$target") ;;
      *) say=NONE; none+=("$name:$target") ;;
    esac
    results=$((results + 1))
    echo "$say  $name for $target: ${result:-no result, exit code $code} ($((SECONDS - start)) s)"
    if [ "$say" != ok ]; then sed 's/^/      /' "$log"; elif [ "$target" = linux-x64 ]; then grep '^note  ' "$log" || true; fi   # examples that weren't checked
  done
done

wanted=$(( ${#names[@]} * $(wc -w <<< "$TARGETS") ))
echo "$results of $wanted results, ${#unfit[@]} don't fit, ${#none[@]} gave none"
[ "$results" = "$wanted" ] || { echo "::error::$results of $wanted were tried"; exit 1; }
[ ${#none[@]} = 0 ] || { echo "::error::No result, so nothing is known about: ${none[*]}"; exit 1; }
if [ -n "$expected" ]; then
  wanted_unfit=()
  for item in ${expected//,/ }; do
    case "$item" in
      *:*) wanted_unfit+=("$item") ;;
      # A library's name stands for the targets where it doesn't fit. If there's none, the name stays, and nothing is equal to that.
      *) of_it=$(printf '%s\n' "${unfit[@]}" | awk -F: -v name="$item" '$1 == name'); wanted_unfit+=(${of_it:-"$item"}) ;;
    esac
  done
  [ "$(printf '%s\n' "${wanted_unfit[@]}" | sort -u)" = "$(printf '%s\n' "${unfit[@]}" | sort)" ] || { echo "::error::These should not fit: $expected. These don't: ${unfit[*]:-none}"; exit 1; }
  echo "Exactly these don't fit, as it should be: $expected"
  exit 0
fi
[ ${#unfit[@]} = 0 ] || { echo "::error::These don't fit what's published beside them: ${unfit[*]}. See docs/MAKING_BINDINGS.md, 'When one library needs another'."
  echo "If a package uses something that the published one it needs hasn't got: publish that one first."
  echo "If a new package changed what a published one uses: keep the old name or form beside the new one. Or publish it with unfit=<that package>, and then that package again."
  exit 1
}
echo "All fit"
