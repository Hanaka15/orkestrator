#!/usr/bin/env bash
# Checks notices.sh in a temporary config folder.
here=$(cd "$(dirname "$0")" && pwd); d=$(mktemp -d) || exit 1; trap 'rm -r "${d:?}"' EXIT; export CLAUDE_CONFIG_DIR=$d; log=$d/orkestrator/memory-log.txt; bad=0
run() { out=$(printf '{"session_id":"%s","hook_event_name":"%s","file_path":"%s"}' "${3:-s1}" "$1" "${2:-}" | bash "$here/../scripts/notices.sh"); [ -z "$out" ] || printf '%s' "$out" | python3 -I -m json.tool >/dev/null || { bad=1; echo "WRONG json: $out"; }; }
has() { case $out in *"$2"*) ;; *) bad=1; echo "WRONG $1: $out" ;; esac; }; quiet() { [ -z "$out" ] || { bad=1; echo "WRONG $1: $out"; }; }
mkdir -p "$d/orkestrator"; echo '2026-01-01 10:00 SAVED in x.md: old' > "$log"
run SessionStart; has watch "\"watchPaths\":[\"$log\"]"; run Stop; quiet old-lines
printf '%s\n' '2026-01-01 10:01 SAVED in x.md: likes "a\b"	tab (by Haiku)' '2026-01-01 10:02 SKILL created: a-b: Adds it' >> "$log"
run FileChanged /other; quiet other-file; run FileChanged "$log"; has brief '\u001b[38;2;126;200;140m💾 Memory updated · x\u001b[39;2m\n  └ likes \"a\\b\" tab (by Haiku)\u001b[22m\n\u001b[38;2;126;200;140m💾 Skill created · a-b\u001b[39;2m\n  └ Adds it\u001b[22m'
run FileChanged "$log"; quiet brief-once; run UserPromptSubmit; has chat 'Skill created'; run Stop; quiet chat-once
printf '%s\n' '2026-01-01 10:03 FORGOTTEN from x.md: - old' '2026-01-01 10:04 SUGGESTED: a rule' $'2026-01-01 10:05 FAILED: bad\e[31m' '2026-01-01 10:06 FULL: x.md' '2026-01-01 10:07 SKILL removed: a-b' '2026-01-01 10:08 SCRIPT created: a.sh: Does it' >> "$log"
run Stop; has forgotten '\u001b[33m💾 Memory forgotten · x\n  └ old\u001b'; has suggested '\u001b[33m💾 Skill or rule suggested\n  └ a rule'; has failed-no-raw-codes '\u001b[31m💾 Memory helper failed\n  └ bad[31m\u001b'; has full '\u001b[31m💾 Memory file is full\n  └ x.md'; has script '💾 Script created · a.sh'; has removed '\u001b[33m💾 Skill removed · a-b\u001b'
run Stop "" ../x; quiet bad-id; run Stop "" s2; quiet unknown-session
[ $bad = 0 ] && echo PASS || { echo FAILED; exit 1; }
