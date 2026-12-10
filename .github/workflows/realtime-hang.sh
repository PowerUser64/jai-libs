#!/bin/bash
# Diagnostic for realtime-hang: runs a program over and over and counts the runs that stop making progress.
# usage: realtime-hang.sh LABEL EXE MODE LOAD CAP BUDGET_SECONDS LIMIT_SECONDS
#   MODE  first: a run passes once the program has printed its "producer:" line, and is then killed, so only the
#         ring/stop phase is exercised, many times. full: the whole program, which must exit 0.
#   LOAD  how many busy loops per CPU run alongside it.
# Bash 3.2 (macOS). Prints a RESULT line; hanging is what's being counted, so a hang doesn't fail this script.
label=$1; exe=$2; mode=$3; load=$4; cap=$5; budget=$6; limit=$7
out=$(mktemp); samples=0; runs=0; hangs=0; slow=0; other=0
cpus=$(getconf _NPROCESSORS_ONLN)
spinners=""
n=$((cpus * load))
while [ "$n" -gt 0 ]; do
  ( while :; do :; done ) &
  spinners="$spinners $!"
  n=$((n - 1))
done
trap 'for p in $spinners; do kill -9 "$p" 2>/dev/null; done' EXIT

stack_of() {
  echo "::group::$label: stacks of hung process $1 (run $runs)"
  if [ "$(uname)" = Darwin ]; then
    ps -M -p "$1"
    sample "$1" 2 -file "$out.sample" >/dev/null 2>&1 || sudo sample "$1" 2 -file "$out.sample" >/dev/null 2>&1
    head -70 "$out.sample"
  else
    for t in /proc/"$1"/task/*; do
      echo "$t: $(cut -d' ' -f3,14,15 "$t/stat") wchan=$(cat "$t/wchan" 2>/dev/null)"
    done
    sudo gdb -q -batch -p "$1" -ex 'thread apply all bt 12' 2>&1 | grep -v '^warning\|^\[New\|libthread_db'
  fi
  echo "::endgroup::"
}

begun=$SECONDS
while [ "$runs" -lt "$cap" ] && [ $((SECONDS - begun)) -lt "$budget" ]; do
  "$exe" > "$out" 2>&1 &
  pid=$!
  started=$SECONDS
  state=running
  while [ "$state" = running ]; do
    if ! kill -0 "$pid" 2>/dev/null; then state=exited; break; fi
    if [ "$mode" = first ] && grep -q '^producer:' "$out"; then state=passed; break; fi
    if [ $((SECONDS - started)) -ge "$limit" ]; then state=limit; break; fi
    sleep 0.02
  done
  runs=$((runs + 1))
  case $state in
    exited)
      if wait "$pid"; then
        if grep -q 'WRONG\|[1-9][0-9]* wrong' "$out"; then other=$((other + 1)); echo "$label: wrong result:"; cat "$out"; fi
      else
        other=$((other + 1)); echo "$label: run $runs exited with $?"; cat "$out"
      fi ;;
    passed)
      kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null ;;
    limit)
      if [ "$samples" -lt 3 ]; then samples=$((samples + 1)); stack_of "$pid"; fi
      # Still there a while later? Otherwise it was only slow.
      sleep 10
      if kill -0 "$pid" 2>/dev/null; then hangs=$((hangs + 1)); echo "$label: run $runs HUNG, output so far: $(cat "$out")"
      else slow=$((slow + 1)); fi
      kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null ;;
  esac
done
line="RESULT $label mode=$mode load=${load}x${cpus}cpus runs=$runs hangs=$hangs slow=$slow other=$other seconds=$((SECONDS - begun))"
echo "$line"
[ -z "$GITHUB_STEP_SUMMARY" ] || echo "$line" >> "$GITHUB_STEP_SUMMARY"
rm -f "$out" "$out.sample"
