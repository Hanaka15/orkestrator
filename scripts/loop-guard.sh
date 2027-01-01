#!/usr/bin/env bash
# Hook after every tool call; does nothing outside workers. Notices when the same action keeps giving the
# same result, and tells the worker to change approach or stop. Uses no AI.
input=$(head -c 200000)
case $input in *'"agent_type":"orkestrator:worker"'*) ;; *) exit 0 ;; esac
case $input in *orkestrator-task*) exit 0 ;; esac   # status checks may repeat
common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd) || exit 0
id=$(printf '%s' "$input" | sed -n 's/.*"agent_id":"\([A-Za-z0-9_-]*\)".*/\1/p' | head -1); [ -n "$id" ] || exit 0
dir=$common/orkestrator/loops; mkdir -p "$dir" 2>/dev/null || exit 0
log=$dir/$id
# Same tool, input and result. Ignore call IDs and how long things took, but keep other
# numbers, so going from 5 failed tests to 3 counts as progress.
key=$(printf '%s' "${input#*\"tool_name\":}" | sed -E 's/"tool_use_id":"[^"]*"//g; s/"duration_ms":[0-9.]+//g; s/[0-9]+(\.[0-9]+)? ?(ms|s|sec|seconds)([^A-Za-z0-9]|$)/\3/g; s/duration_ms [0-9.]+//g; s/[0-9]{1,2}:[0-9]{2}:[0-9]{2}//g' | cksum | tr ' ' -)
echo "$key" >> "$log"
row=$(tail -40 "$log" | awk -v k="$key" '{ if ($0 == k) { n++; run++ } else run = 0 } END { print n + 0, run + 0 }')
total=${row% *}; run=${row#* }
say() { echo "$1" >&2; exit 2; }
if [ "$total" -ge 6 ]; then
  say "LOOP: this exact action has now given the same result $total times. Stop trying. Commit what works, run the task script's stop command with BLOCKED and say what you tried and what you think the cause is, then report."
elif [ "$run" -ge 3 ]; then
  say "LOOP: you did the same thing $run times in a row with the same result. Doing it again will not help. Use the result you have, or try something different."
elif [ "$total" -eq 4 ]; then
  say "LOOP: the result is still exactly the same after $total tries, so your changes are not reaching the cause. Stop editing. Find the cause first, for example by checking your assumptions one at a time."
fi
exit 0
