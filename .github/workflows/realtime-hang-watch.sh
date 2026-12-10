#!/bin/bash
# Samples up to 3 processes called NAME that have lived past AGE seconds, while something else runs them. Stops when killed.
name=$1; age=$2; seen=""; first=0; taken=0
while [ "$taken" -lt 3 ]; do
  pid=$(pgrep -nx "$name" || true)
  if [ -n "$pid" ] && [ "$pid" = "$seen" ]; then
    if [ $((SECONDS - first)) -ge "$age" ]; then
      echo "watch: $name pid $pid alive for $age s; parent:"; ps -o pid,ppid,stat,time,comm -p "$pid" -p "$(ps -o ppid= -p "$pid")"
      if [ "$(uname)" = Darwin ]; then
        ps -M -p "$pid"; sample "$pid" 2 -file "$RUNNER_TEMP/s.txt" >/dev/null 2>&1 || sudo sample "$pid" 2 -file "$RUNNER_TEMP/s.txt" >/dev/null 2>&1; head -70 "$RUNNER_TEMP/s.txt"
        lsof -p "$pid" 2>/dev/null | head -20
      else
        sudo gdb -q -batch -p "$pid" -ex 'thread apply all bt 12' 2>&1 | grep -v '^warning\|^\[New\|libthread_db'
      fi
      taken=$((taken + 1)); seen=""
    fi
  else
    seen=$pid; first=$SECONDS
  fi
  sleep 2
done
