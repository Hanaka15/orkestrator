#!/usr/bin/env bash
# Checks that the repo holds only the harness, nothing personal, and works from any folder.
root=$(cd "$(dirname "$0")/.." && pwd); d=$(mktemp -d) || exit 1; trap 'rm -r "${d:?}"' EXIT; bad=0
wrong() { bad=1; echo "WRONG $*"; }
cd "$root" || exit 1
files=$(git ls-files)
extra=$(printf '%s\n' "$files" | grep -Ev '^(\.gitignore|README\.md|LICENSE|\.claude-plugin/(plugin|marketplace)\.json|agents/(orkestrator|worker|reviewer)\.md|bin/orkestrator-(task|memory)|hooks/hooks\.json|scripts/[a-z-]+\.sh|skills/save-lesson/SKILL\.md|tests/[a-z]+-test\.sh)$')
[ -z "$extra" ] || wrong "files that do not belong here: $extra"
found=$(git grep -nE '/home/[a-z]|/Users/[a-z]|\.claude/orkestrator/[a-z-]+\.sh|[A-Za-z0-9._]+@(gmail|outlook|hotmail)\.' -- . ':!tests/package-test.sh' ':!README.md')
[ -z "$found" ] || wrong "personal or fixed path: $found"

# Every hook, from a copy with a space in its path, as Claude Code runs it.
p="$d/my plugins/ork"; mkdir -p "$p" "$d/repo" "$d/config"; cp -R agents bin hooks scripts "$p/"
export CLAUDE_CONFIG_DIR=$d/config CLAUDE_PLUGIN_ROOT=$p ORKESTRATOR_KEEPER=1
cd "$d/repo" && git init -q . || exit 1
hook() { printf '%s' "$2" | bash "$p/scripts/$1.sh" 2>&1; }
commands=$(sed -n 's/.*"command": "\(.*\)",*$/\1/p' "$p/hooks/hooks.json" | sed 's/\\"/"/g' | sort -u)
[ "$(printf '%s\n' "$commands" | wc -l | tr -d ' ')" = 5 ] || wrong "hooks.json should name 5 scripts: $commands"
while IFS= read -r c; do
  out=$(printf '{"session_id":"s1","hook_event_name":"Stop","agent_type":"other","prompt":"hi"}' | bash -c "$c" 2>&1) || wrong "hook failed: $c: $out"
done <<< "$commands"
[ ! -e .git/orkestrator ] || wrong "a session without Orkestrator was recorded"
out=$(hook save-request '{"agent_type":"orkestrator:orkestrator","prompt":"Do it"}'); case $out in *"REQUEST 1"*) ;; *) wrong "save-request: $out" ;; esac
for i in 1 2 3; do out=$(hook loop-guard '{"agent_id":"a","agent_type":"other","tool_name":"Bash","x":1}'); done; [ -z "$out" ] || wrong "loop-guard outside a worker: $out"
out=$(PATH="$p/bin:$PATH" orkestrator-task status 2>&1); case $out in *"No open tasks"*) ;; *) wrong "orkestrator-task: $out" ;; esac
out=$(PATH="$p/bin:$PATH" orkestrator-memory log 2>&1); case $out in *"Nothing yet"*) ;; *) wrong "orkestrator-memory: $out" ;; esac
[ $bad = 0 ] && echo PASS || { echo FAILED; exit 1; }
