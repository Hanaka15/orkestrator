# Orkestrator

A development manager for Claude Code. You talk to one session that stays free to answer. It
hands the work to background workers, has the result checked, and merges it.

- **Workers** each work in their own git worktree and branch, so they cannot disturb your files.
- **A reviewer** compares finished work with your own words before it is merged.
- **A script, not the AI, guards the rules:** it runs the tests, checks which files a worker may
  change, and does the merging. It refuses to work on `main` or `master`, and never pushes.
- **Memory:** lasting facts, decisions and fixes are saved for later sessions, and shown to you.

## Requirements

- Claude Code, signed in, with `claude` on your `PATH`
- git 2.31 or newer, and bash 3.2 or newer
- Linux or macOS

## Install

```sh
claude plugin marketplace add Hanaka15/orkestrator
claude plugin install orkestrator@orkestrator
```

From a folder on your computer, use its path in the first command instead.

Then add this to `~/.claude/settings.json`. Merge it with what is there already:

```json
{
  "agent": "orkestrator:orkestrator",
  "worktree": { "baseRef": "head" },
  "permissions": {
    "allow": ["Bash(orkestrator-task *)", "Bash(orkestrator-memory *)"],
    "ask": ["Bash(orkestrator-task allow-test *)", "Bash(git push *)", "Bash(git reset *)"]
  }
}
```

- `worktree.baseRef` is required. Without it, workers can start from the wrong commit.
- `agent` makes Orkestrator your normal session. Leave it out to start it only when you want it,
  with `claude --agent orkestrator:orkestrator`.
- `permissions` saves you from approving every step of the task script.

## First use

1. Open a terminal in a git project with at least one commit, and start `claude` there. Workers
   cannot start from a folder that is not a git repo.
2. Ask for something. Small things are done at once; bigger ones go to a worker.
3. Say "solo" to have it done without a worker, or "use workers" for the opposite.

Useful commands, which you can also ask Claude to run:

| Command | What it does |
|---|---|
| `orkestrator-task status` | open tasks in this project |
| `orkestrator-task help` | all task commands |
| `orkestrator-memory memories` | what is saved |
| `orkestrator-memory forget <words>` | remove saved facts with these words |
| `orkestrator-memory scripts` | helper scripts that every project can use |
| `/orkestrator:save-lesson` | save what was just done as a reusable skill |

The commands exist inside Claude Code, not in your normal terminal.

## Cost

Everything runs on your own Claude plan. Workers and the reviewer use Sonnet.

After answers, a small background call to Haiku reads the new part of the conversation and saves
facts worth keeping. It does this in every Claude Code session while the plugin is on. To stop it,
ask Claude to run `orkestrator-memory auto off`; `auto on` starts it again.

## Where data is stored

Nothing is stored in this repo or sent anywhere except to Claude.

| Data | Place |
|---|---|
| Tasks and your requests | `.git/orkestrator/` in each project, never committed |
| Facts about a project | `~/.claude/projects/<project>/memory/` |
| Facts about you | `~/.claude/rules/my-preferences.md` |
| Memory log and settings | `~/.claude/orkestrator/` |
| Shared scripts | `~/.claude/scripts/` |
| Saved skills | `.claude/skills/` in the project, or `~/.claude/skills/` |

## Other MCP servers

The manager can use only the tools listed in `agents/orkestrator.md`. To let it use an MCP server,
copy that file to `~/.claude/agents/my-orkestrator.md`, change `name` to `my-orkestrator`, add
`mcp__<server>` to `tools`, and set `"agent": "my-orkestrator"`. The words you type are then no
longer saved for the workers, because that hook only follows the plugin's own agent.

## Update and uninstall

```sh
claude plugin marketplace update orkestrator && claude plugin update orkestrator@orkestrator
claude plugin uninstall orkestrator@orkestrator
```

After uninstalling, also remove the settings above. Your tasks and memories stay until you delete
the folders listed under "Where data is stored".

## Tests

```sh
for t in tests/*-test.sh; do bash "$t"; done
```

`notices-test.sh` also needs `python3`.
