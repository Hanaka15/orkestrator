#!/usr/bin/env bash
# Shows new lines of Orkestrator's memory log to the user. Uses no AI and changes no memory.
# FileChanged gives a brief notice at once. The next prompt or answer puts it in the chat.
home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}; log=$home/orkestrator/memory-log.txt; state=$home/orkestrator/notice-state
input=$(cat); field() { printf '%s' "$input" | sed -n "s/.*\"$1\": *\"\([^\"]*\)\".*/\1/p"; }
event=$(field hook_event_name); id=$(field session_id)
case $id in ''|*[!A-Za-z0-9-]*) exit 0 ;; esac
mkdir -p "$state" && touch "$log" || exit 0
total=$(wc -l < "$log" | tr -d ' ')
esc() { tr -d '\000-\010\013-\037' | tr '\t' ' ' | sed 's/\\/\\\\/g; s/"/\\"/g'; }
if [ "$event" = SessionStart ]; then
  [ -e "$state/$id.chat" ] || echo "$total" | tee "$state/$id.chat" > "$state/$id.brief"
  find "$state" -type f -mtime +60 -delete 2>/dev/null
  printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","watchPaths":["%s"]}}\n' "$(printf '%s' "$log" | esc)"; exit 0
fi
if [ "$event" = FileChanged ]; then [ "$(field file_path)" = "$log" ] || exit 0; at=$state/$id.brief; else at=$state/$id.chat; fi
seen=$(cat "$at" 2>/dev/null || echo "$total"); echo "$total" > "$at"
[ "$total" -gt "$seen" ] || exit 0
# The colors go in after esc, so the log itself can never send terminal codes.
# Green is a fixed shade, since a theme can draw its own green as gray.
green='\\u001b[38;2;126;200;140m'; dim='\\u001b[39;2m'; undim='\\u001b[22m'; yellow='\\u001b[33m'; red='\\u001b[31m'; under='\\n  └ '; off='\\u001b[39m'
new=$(sed -n "$((seen + 1)),${total}p" "$log" | cut -c18- | tail -8 | esc | sed -E "
s/^SAVED in ([^:]*)\.md: (.*)/${green}💾 Memory updated · \1$dim$under\2$undim/
s/^FORGOTTEN from ([^:]*)\.md: (- )?(.*)/${yellow}💾 Memory forgotten · \1$under\3$off/
s/^SCRIPT ([^:]*): ([^:]*): (.*)/${green}💾 Script \1 · \2$dim$under\3$undim/
s/^SKILL ([^:]*): ([^:]*): (.*)/${green}💾 Skill \1 · \2$dim$under\3$undim/
s/^SKILL ([^:]*): ([^:]*)$/${yellow}💾 Skill \1 · \2$off/
s/^SUGGESTED: (.*)/${yellow}💾 Skill or rule suggested$under\1$off/
s/^FAILED: (.*)/${red}💾 Memory helper failed$under\1$off/
s/^FULL: (.*)/${red}💾 Memory file is full$under\1$off/" | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }')
printf '{"systemMessage":"%s"}\n' "$new"
