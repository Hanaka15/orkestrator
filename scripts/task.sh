#!/usr/bin/env bash
# Orkestrator task control. State is kept in .git/orkestrator/tasks (git config format),
# shared by all worktrees and never committed. Needs only bash and git.
#
# Manager, in the main checkout:
#   new [--review] [--simple] "<goal>" <owned path>...   create a task. Folders end with /,
#                      and all means any file. --simple skips the check by a second agent,
#                      --review makes that check approve the exact commit that is merged
#   launch ID          make a queued task ready to start
#   revise ID "<full new goal>"               raise the revision
#   diff ID            show what the checker needs to know
#   approve ID VERSION            the checker found nothing wrong: merge that version
#   fix ID VERSION "<mistakes>"   the checker found mistakes: back to the worker
#                      VERSION comes from diff, so a verdict on older work is refused
#   waive ID "<why>"   accept failed or missing tests, only after the user says so
#   merge ID           merge a finished task that is still waiting
#   reassign ID        give a lost task to a new worker     cancel ID
#   clean              remove worktrees and branches that are fully merged
# Worker, in its own worktree:
#   start ID REV       first command, claims the worktree
#   check ID REV       still the right revision and worktree?
#   done ID REV "<test command>"    runs the tests itself. If they pass, the work waits for
#                      the check, or is merged if it is simple or was checked before
#   done ID REV NONE "<why>"        when there is nothing to test
#   stop ID REV BLOCKED|PARTIAL "<question, or what is left>"
# Both: status [ID]
# User only: allow-test "<command>"   allow another test command in this project
set -u
die() { echo "FAIL: $*"; exit 1; }
cmd=${1:-help}; [ $# -eq 0 ] || shift
case $cmd in help|-h|--help) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;; esac
top=$(git rev-parse --show-toplevel 2>/dev/null) && cd "$top" || die "not in a git repo"
common=$(cd "$(git rev-parse --git-common-dir)" && pwd) || die "cannot find the git folder"
gitdir=$(cd "$(git rev-parse --git-dir)" && pwd)
dir=$common/orkestrator; db=$dir/tasks; mkdir -p "$dir" && touch "$db" || die "cannot write $dir"

lock=$dir/lock; i=0
lock_() { i=0; until mkdir "$lock" 2>/dev/null; do
  i=$((i+1)); [ $i -lt 100 ] || die "locked by another command. If none is running, delete $lock"
  sleep 0.1
done; }
lock_
tmp=$dir/tmp.$$; trap 'rm -f "$tmp"; rmdir "$lock" 2>/dev/null' EXIT; trap 'exit 1' INT TERM

get() { git config -f "$db" --get "task.$1.$2" 2>/dev/null; }
set_() { git config -f "$db" "task.$1.$2" "$3" || die "cannot save the task"; }
unset_() { git config -f "$db" --unset-all "task.$1.$2" 2>/dev/null; return 0; }
owned() { git config -f "$db" --get-all "task.$1.owned"; }
ids() { git config -f "$db" --name-only --get-regexp '^task\..*\.status$' 2>/dev/null | sed 's/^task\.//; s/\.status$//'; }
# Test commands run without asking the user, so only known test tools are accepted.
testable() {
  local part rest=$1
  case $1 in *[\;\|\<\>\`\$\(\)\{\}\\]*|*'
'*) return 1 ;; esac
  while [ -n "$rest" ]; do
    part=${rest%%&&*}; [ "$part" = "$rest" ] && rest= || rest=${rest#*&&}
    part=$(echo "$part" | sed 's/^ *//; s/ *$//'); case $part in *'&'*|'') return 1 ;; esac
    printf '%s\n' "$part" | grep -Eq '^((npm|pnpm|yarn|bun) (test|t|run (test|check|lint|typecheck|build)[A-Za-z0-9:_-]*)|node --test|(npx |pnpm exec |bunx )?(vitest|jest|mocha|tsc|eslint)|(uv run |poetry run )?(pytest|python3? -m (pytest|unittest)|ruff check|mypy)|cargo (test|check|clippy)|go (test|vet)|make [A-Za-z0-9_-]*(test|check|lint)|dotnet test|mvn test|(\./)?gradlew? test|ctest|lune run [A-Za-z0-9_/.-]*(test|check)|selene|stylua --check|(ba)?sh [A-Za-z0-9_/.-]*test[A-Za-z0-9_/.-]*)( |$)' || return 1
  done
}
active() { case $(get "$1" status) in READY-TO-START|RUNNING|BLOCKED|PARTIAL|DONE) return 0 ;; esac; return 1; }
under() { case $2 in all) return 0 ;; */) [ "${1#"$2"}" != "$1" ] ;; *) [ "$1" = "$2" ] ;; esac; }
manager() { [ "$gitdir" = "$common" ] || die "'$cmd' is for the manager, in the main checkout"; }
task() { id=${1:-}; [ -n "$id" ] && st=$(get "$id" status) || die "unknown task '${id}'"; rev=$(get "$id" rev); }
show() {
  echo "$1 r$(get "$1" rev) $(get "$1" status) | $(get "$1" goal | head -1 | cut -c1-90) | owns: $(owned "$1" | tr '\n' ' ')"
}
# Is the caller in the worktree that this task claimed, on the current revision?
mine() {
  [ "$gitdir" != "$common" ] || die "WRONG PLACE: this is the main checkout, not your worktree. Change nothing and stop."
  [ "$(get "$id" worktree)" = "$top" ] || die "WRONG PLACE: $id belongs to '$(get "$id" worktree)'. Change nothing and stop."
  case $st in CANCELLED|MERGED|QUEUED) die "$id is $st. Stop working on it." ;; esac
  [ "${1#r}" = "$rev" ] || { echo "CHANGED: $id is now r$rev. Follow this goal, then use r$rev:"; get "$id" goal; exit 1; }
}
# Why can this task not start now? Prints nothing if it can.
conflict() {
  local o t p n=0
  for o in $(ids); do
    [ "$o" != "$1" ] && active "$o" || continue
    n=$((n+1))
    while IFS= read -r t; do while IFS= read -r p; do
      if under "$t" "$p" || under "$p" "$t"; then echo "overlaps $o on $t"; return; fi
    done < <(owned "$o"); done < <(owned "$1")
  done
  [ $n -lt 6 ] || echo "6 tasks are already active"
}
launch() {
  local why; why=$(conflict "$1")
  if [ -n "$why" ]; then set_ "$1" status QUEUED; echo "QUEUED: $why"
  else
    set_ "$1" status READY-TO-START
    [ -z "$(git status --porcelain)" ] || echo "NOTE: uncommitted changes here are not visible to workers"
  fi
}

# A verdict only counts for the exact request and commit that the checker was given.
version() { echo "r$(get "$id" rev)-$(get "$id" commit)"; }
current() { [ -n "$(get "$id" commit)" ] && [ "$1" = "$(version)" ] || die "that verdict is for '$1', but the finished version of $id is '$(version)'. Run diff and have that one checked."; }
# Has this commit been checked enough? A normal task needs one check, a --review task needs
# approval of the exact commit.
cleared() {
  case $(get "$id" review) in no) return 0 ;; check) [ "$(get "$id" checked)" = yes ] && return 0 ;; esac
  [ "$(get "$id" approved)" = "$1" ]
}
# Merges the finished task in $id into its branch, in the main checkout. Runs in a subshell.
# Returns 0 merged, 1 refused with nothing changed, 2 conflict and undone.
integrate() {
  local root b c s w f p o q ok bad=0
  no() { echo "FAIL: $*"; bad=1; }
  root=$(get "$id" root); c=$(get "$id" commit); b=$(get "$id" branch)
  cd "$root" || return 1
  if git merge-base --is-ancestor "$c" HEAD; then set_ "$id" status MERGED; echo "MERGED: $id was already in $b"; return 0; fi
  [ "$(git branch --show-current)" = "$b" ] || no "the main checkout is not on $b"
  s=$(git status --porcelain --untracked-files=no) || return 1
  [ -z "$s" ] || no "the main checkout has uncommitted changes"
  case $(get "$id" tests) in PASS|WAIVED) ;; *) no "tests: $(get "$id" tests), $(get "$id" evidence)" ;; esac
  cleared "$c" || no "the check has not approved $c"
  w=$(get "$id" worktree)
  if [ -d "$w" ]; then
    [ "$(git -C "$w" rev-parse HEAD)" = "$c" ] && [ -z "$(git -C "$w" status --porcelain)" ] || no "the worker changed something after it was done"
  fi
  f=$(git merge-base HEAD "$c") && git diff --name-only --no-renames -z "$f" "$c" > "$tmp" || { echo "FAIL: git diff failed"; return 1; }
  while IFS= read -r -d '' p; do
    ok=0; while IFS= read -r o; do under "$p" "$o" && ok=1; done < <(owned "$id"); [ $ok = 1 ] || no "not owned: $p"
    q=$p; while [ "$q" != . ]; do
      if { [ -f "$q" ] || [ -L "$q" ]; } && ! git ls-files --error-unmatch -- ":(literal)$q" >/dev/null 2>&1; then no "an untracked file is in the way: $q"; fi
      q=$(dirname -- "$q"); done
  done < "$tmp"
  [ $bad = 0 ] || return 1
  git merge -m "Merge $id: $(get "$id" goal | head -1 | cut -c1-60)" "$c" > "$tmp" 2>&1 || { tail -4 "$tmp"; git merge --abort 2>/dev/null; echo "FAIL: merge undone"; return 2; }
  set_ "$id" status MERGED; echo "MERGED: $id r$rev into $b ($(git rev-parse --short HEAD))"
}
# Tests have passed: merge, or wait for review.
finish() {
  local r; set_ "$id" status DONE
  if ! cleared "$(get "$id" commit)"; then echo "OK: tests pass. $id r$rev is DONE and waits for the check. Report and end your turn."; return 0; fi
  (integrate); r=$?
  case $r in
    0) waiting ;;
    2) set_ "$id" status RUNNING; echo "Your change conflicts with newer work. Run: git merge $(get "$id" branch). Fix it, then run done again."; return 1 ;;
    *) echo "OK: $id r$rev DONE, waiting for Orkestrator to merge it" ;;
  esac
}
waiting() { local o; for o in $(ids); do [ "$(get "$o" status)" = QUEUED ] && [ -z "$(conflict "$o")" ] && echo "Can launch now: $(show "$o")"; done; true; }

case $cmd in
status)
  if [ $# -gt 0 ]; then task "$1"; show "$id"; git config -f "$db" --get-regexp "^task\.$id\." | sed "s/^task\.$id\./  /"; exit 0; fi
  n=0
  [ ! -s "$dir/requests.md" ] || echo "The user's own words: $dir/requests.md"
  for id in $(ids); do
    active "$id" || [ "$(get "$id" status)" = QUEUED ] || continue
    n=$((n+1)); show "$id"
    [ -z "$(get "$id" note)" ] || echo "    note: $(get "$id" note | head -3)"
    w=$(get "$id" worktree); [ -z "$w" ] || [ -d "$w" ] || echo "    worktree is gone: use reassign"
  done
  [ $n -gt 0 ] || echo "No open tasks" ;;

new)
  manager; review=check; simple=no
  while :; do case ${1:-} in --review) review=yes; shift ;; --simple) simple=yes; shift ;; *) break ;; esac; done
  [ $simple = no ] || [ $review = yes ] || review=no   # --review always wins
  [ $# -ge 2 ] && [ -n "$1" ] || die 'usage: new [--review] [--simple] "<goal>" <owned path>...'
  goal=$1; shift; b=$(git branch --show-current)
  git rev-parse --verify --quiet HEAD >/dev/null || die "the repo needs at least one commit"
  case $b in '') die "check out a branch first" ;; main|master) die "create a feature branch first: git switch -c <name>" ;; esac
  for p in "$@"; do case "/${p%/}/" in *//*|*/../*|*/./*|*'*'*|*\\*) die "bad path: $p" ;; esac; done
  x=$(git rev-parse --git-path info/exclude); mkdir -p "$(dirname "$x")"
  grep -Fxq .claude/worktrees/ "$x" 2>/dev/null || printf '\n.claude/worktrees/\n' >> "$x"
  n=$(git config -f "$db" --get counter.last 2>/dev/null || echo 0); n=$((n+1)); git config -f "$db" counter.last $n || die "cannot save"
  id=T$n; set_ $id status QUEUED; set_ $id rev 1; set_ $id goal "$goal"; set_ $id branch "$b"; set_ $id root "$top"; set_ $id review $review; set_ $id restarts 0
  for p in "$@"; do git config -f "$db" --add "task.$id.owned" "$p" || die "cannot save"; done
  launch $id; show $id ;;

launch) manager; task "${1:-}"; [ "$st" != READY-TO-START ] || { echo "OK: $id is ready already. Start its worker."; exit 0; }
  [ "$st" = QUEUED ] || die "$id is $st"; launch "$id"; show "$id" ;;

revise)
  manager; task "${1:-}"; [ -n "${2:-}" ] || die 'usage: revise ID "<full new goal>"'
  case $st in MERGED|CANCELLED) die "$id is $st. Make a new task." ;; esac
  set_ "$id" rev $((rev+1)); set_ "$id" goal "$2"; unset_ "$id" approved; unset_ "$id" checked; unset_ "$id" rejected; unset_ "$id" commit; unset_ "$id" tests
  case $st in DONE) set_ "$id" status RUNNING ;; esac
  show "$id" ;;

start)
  task "${1:-}"; [ "$gitdir" != "$common" ] || die "WRONG PLACE: this is the main checkout, not your worktree. Change nothing and stop."
  [ "$st" = READY-TO-START ] || die "$id is $st, so it cannot be started"
  for o in $(ids); do active "$o" && [ "$(get "$o" worktree)" = "$top" ] && die "this worktree already belongs to $o"; done
  git merge-base --is-ancestor "$(get "$id" branch)" HEAD || die "this worktree does not start from $(get "$id" branch). Is worktree.baseRef set to head?"
  set_ "$id" worktree "$top"; set_ "$id" workbranch "$(git branch --show-current)"; set_ "$id" status RUNNING
  echo "OK: $id r$rev"; get "$id" goal; echo "You own: $(owned "$id" | tr '\n' ' ')"
  [ ! -s "$dir/requests.md" ] || echo "The user's own words: $dir/requests.md"
  for o in $(ids); do [ "$o" != "$id" ] && active "$o" && echo "Others: $(show "$o")"; done
  for f in "$(get "$id" root)"/.claude/skills/*/SKILL.md "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/skills/*/SKILL.md; do
    [ -f "$f" ] && ! grep -q '^disable-model-invocation: true' "$f" || continue
    echo "Skill: $f: $(awk '/^description:/ { d = NR; sub(/^description: *[>|]?-? */, ""); printf "%s ", $0; next } d && !/^ / { exit } d { gsub(/^ +/, ""); printf "%s ", $0 }' "$f" | cut -c1-120)"
  done | head -12
  bash "$(dirname "$0")/memory.sh" scripts | grep -v '^No saved' | head -21; true ;;

check) task "${1:-}"; mine "${2:-}"; [ "$st" = RUNNING ] || set_ "$id" status RUNNING; echo "OK: $id r$rev" ;;

done)
  task "${1:-}"; mine "${2:-}"; r=${3:-}; [ -n "$r" ] || die 'usage: done ID REV "<test command>"'
  [ -z "$(git status --porcelain)" ] || { git status --short | head; die "commit your owned files and remove leftovers first"; }
  c=$(git rev-parse HEAD); f=$(git merge-base "$(get "$id" branch)" HEAD) || die "no shared history"
  git diff --name-only --no-renames -z "$f" "$c" > "$tmp" || die "git diff failed"
  while IFS= read -r -d '' p; do ok=0; while IFS= read -r o; do under "$p" "$o" && ok=1; done < <(owned "$id"); [ $ok = 1 ] || die "you do not own $p"; done < "$tmp"
  # Compare content, not commits, so an empty commit does not count as a fix.
  [ "$(git rev-parse 'HEAD^{tree}')" != "$(get "$id" rejected)" ] || die "this is exactly the version that was rejected. $(get "$id" note). Fix it, or if the check is wrong, use stop with BLOCKED and explain why."
  if [ "$r" = NONE ]; then
    [ -n "${4:-}" ] || die 'usage: done ID REV NONE "<why there is nothing to test>"'
    set_ "$id" tests NONE; set_ "$id" evidence "$4"; set_ "$id" commit "$c"; unset_ "$id" note; set_ "$id" status DONE
    echo "OK: $id r$rev DONE, waiting for Orkestrator because nothing was tested"; exit 0
  fi
  testable "$r" || grep -Fxq -- "$r" "$dir/test-commands" 2>/dev/null || die "not a known test command: $r. Give only the command, such as npm test, without pipes, redirects or other commands. If the project needs another one, use stop with BLOCKED and ask for it."
  # Other workers must not wait for these tests, so let go of the lock while they run.
  out=$dir/$id.test.log; rmdir "$lock"; bash -c "$r" > "$out" 2>&1 < /dev/null; code=$?; lock_
  task "$id"; mine "$2"
  [ "$(git rev-parse HEAD)" = "$c" ] && [ -z "$(git status --porcelain)" ] || { git status --short | head; die "files changed while the tests ran. Ignore or remove what the tests create, then run done again"; }
  set_ "$id" evidence "$r"
  if [ $code != 0 ]; then
    set_ "$id" tests FAIL; echo "TESTS FAILED (exit $code): $r"
    { grep -nEi 'not ok|✖|✗|FAIL|error|expected|actual|assert' "$out" | head -25; echo ...; tail -12 "$out"; } | cut -c1-240
    echo "Nothing was merged. Full log: $out"; exit 1
  fi
  set_ "$id" tests PASS; set_ "$id" commit "$c"; unset_ "$id" note
  finish; exit $? ;;

allow-test)
  manager; [ -n "${1:-}" ] || die 'usage: allow-test "<command>"'; echo "$1" >> "$dir/test-commands"; echo "OK: workers may now test with: $1" ;;

stop)
  task "${1:-}"; mine "${2:-}"; case ${3:-} in BLOCKED|PARTIAL) ;; *) die "use BLOCKED or PARTIAL" ;; esac
  [ -n "${4:-}" ] || die "say what you need or what is left"
  # Claude Code deletes a stopped worker's worktree if it has no changes, so leave a commit.
  [ "$(git merge-base "$(get "$id" branch)" HEAD)" != "$(git rev-parse HEAD)" ] || git commit -q --allow-empty -m "wip: $id" || die "could not save the worktree"
  set_ "$id" status "$3"; set_ "$id" note "$4"; echo "OK: $id $3. End your turn now." ;;

diff)
  manager; task "${1:-}"; [ "$st" = DONE ] || die "$id is $st"; c=$(get "$id" commit)
  git diff "HEAD...$c" > "$dir/$id.diff" || die "git diff failed"
  echo "Request: $dir/requests.md"; echo "Goal: $(get "$id" goal)"; echo "Version: $(version)"; echo "Project: $(get "$id" worktree)"
  echo "Diff: $dir/$id.diff"; echo "Changed files:"; git diff --stat=100 "HEAD...$c" | head -25 ;;

approve)
  # BLOCKED is allowed too: the worker may have shown that the checker was wrong.
  manager; task "${1:-}"; case $st in DONE|BLOCKED) ;; *) die "$id is $st" ;; esac; current "${2:-}"
  set_ "$id" approved "$(get "$id" commit)"; (integrate); r=$?; [ $r = 0 ] || exit 1; waiting
  echo "Think: what from this job could matter later, about the user, this project or how to do this kind of work? Save it now with orkestrator-memory remember or skill. If you are unsure about a fact, save it." ;;

fix)
  manager; task "${1:-}"; [ "$st" = DONE ] || die "$id is $st"; [ -n "${3:-}" ] || die 'usage: fix ID VERSION "<mistakes>"'; current "$2"
  set_ "$id" checked yes; set_ "$id" rejected "$(git rev-parse "$(get "$id" commit)^{tree}")"; set_ "$id" note "The check found: $3"; set_ "$id" status RUNNING; show "$id"
  [ "$(get "$id" review)" = check ] && echo "It merges by itself when the worker is done and the tests pass." || echo "It needs a new check after the fix." ;;

waive) manager; task "${1:-}"; [ "$st" = DONE ] && [ -n "${2:-}" ] || die 'usage: waive ID "<why>", on a finished task'; set_ "$id" tests WAIVED; set_ "$id" waived "$2"; echo "OK: $id tests waived" ;;
cancel) manager; task "${1:-}"; [ "$st" != MERGED ] || die "$id is merged"; set_ "$id" status CANCELLED; echo "OK: $id cancelled. Its work is kept in $(get "$id" workbranch)" ;;

reassign)
  manager; task "${1:-}"; case $st in RUNNING|BLOCKED|PARTIAL|DONE|READY-TO-START) ;; *) die "$id is $st" ;; esac
  n=$(get "$id" restarts); [ "$n" -lt 2 ] || die "$id was already restarted twice. Tell the user what is stuck."
  echo "Old work: branch '$(get "$id" workbranch)', note: $(get "$id" note)"
  set_ "$id" restarts $((n+1)); for k in worktree commit tests approved; do unset_ "$id" $k; done
  set_ "$id" status READY-TO-START; show "$id" ;;

merge)
  manager; task "${1:-}"; [ "$st" = DONE ] || die "$id is $st, not DONE"
  (integrate); r=$?; [ $r = 0 ] || exit 1
  waiting ;;

clean)
  manager
  [ -d "$dir/loops" ] && find "$dir/loops" -type f -mtime +2 -exec rm -f {} +
  for id in $(ids); do
    [ "$(get "$id" status)" = MERGED ] || continue
    w=$(get "$id" worktree); wb=$(get "$id" workbranch); c=$(get "$id" commit)
    git merge-base --is-ancestor "${c:-none}" HEAD 2>/dev/null || { echo "KEPT $id: not in the current branch"; continue; }
    if [ -d "$w" ]; then
      [ "$(git -C "$w" rev-parse HEAD)" = "$c" ] && [ -z "$(git -C "$w" status --porcelain)" ] || { echo "KEPT $id: it has newer work in $w"; continue; }
      git worktree unlock "$w" 2>/dev/null; git worktree remove "$w" || { echo "KEPT $id: $w"; continue; }
    fi
    if git rev-parse --verify --quiet "refs/heads/$wb" >/dev/null; then git branch -q -d "$wb" || { echo "KEPT $id: branch $wb"; continue; }; echo "CLEANED $id"; fi
  done; true ;;
*) die "unknown command '$cmd'; see orkestrator-task help" ;;
esac
