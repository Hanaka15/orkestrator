#!/usr/bin/env bash
# UserPromptSubmit hook for Orkestrator. Saves the user's own words to
# .git/orkestrator/requests.md, so workers can read them and nobody has to retype them.
# Starts a new file when no tasks are open. Never blocks the prompt.
input=$(cat)
case $input in *'"agent_type":"orkestrator:orkestrator"'*) ;; *) exit 0 ;; esac   # other sessions
common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd) || exit 0
dir=$common/orkestrator; mkdir -p "$dir" 2>/dev/null || exit 0
text=$(printf '%s\n' "$input" | awk '{
  gsub(/\\\\/, "\001"); gsub(/\\"/, "\002")
  k = "\"prompt\":\""; i = index($0, k); if (!i) exit
  s = substr($0, i + length(k)); j = index(s, "\""); if (j) s = substr(s, 1, j - 1)
  gsub(/\\r/, "", s); gsub(/\\n/, "\n", s); gsub(/\\t/, "\t", s); gsub(/\\\//, "/", s)
  gsub(/\002/, "\"", s); gsub(/\001/, "\\", s); print s; exit
}')
case $text in
  '<task-notification>'*MERGED*)
    echo "If this job showed steps that are worth repeating, save them now as a skill (see Memory)."
    exit 0 ;;
  ''|'<'*|/*) exit 0 ;;   # other messages from Claude Code itself, and commands
esac
f=$dir/requests.md
open=$(git config -f "$dir/tasks" --get-regexp '^task\..*\.status$' 2>/dev/null | grep -Evc ' (MERGED|CANCELLED)$')
[ "${open:-0}" -gt 0 ] || : > "$f"
n=$(($(grep -c '^===== REQUEST ' "$f" 2>/dev/null) + 1))
printf '===== REQUEST %s =====\n%s\n\n' "$n" "$text" >> "$f"
echo "This request is saved word for word as REQUEST $n in $f"
