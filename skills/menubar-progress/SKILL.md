---
name: menubar-progress
description: Show the progress of long-running work (builds, crawls, data jobs, deploys, batches of subtasks, background agents) in the macOS menu bar so the user can glance at it without asking. Use whenever you start something that runs longer than a couple of minutes, or several processes in parallel, and the user would otherwise ask "how is it going?".
---

# Report long-running work to the menu bar

The user cannot see your background processes. One line in the menu bar
(`1 failed · 2 active`) summarizes the work. The menu shows failures and active
tasks, with successful tasks under Completed. The `mbp` CLI writes one JSON file
per task for the menu bar app to read.

## How

0. Find the CLI. Examples below use `${CLAUDE_PLUGIN_ROOT}/bin/mbp`; if that variable is empty in
   your shell, use `mbp` from PATH, or resolve it once:
   `MBP=$(ls ~/.claude/plugins/cache/*/menubar-progress/*/bin/mbp | tail -1)`.
1. Make sure the app runs: `${CLAUDE_PLUGIN_ROOT}/bin/mbp start` (idempotent, builds on first run).
2. Pick the lightest way to feed a task:
   - **A command with a clear end**: wrap it. Running → ok/fail by exit code.

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/bin/mbp wrap build --group ci -- make -j4
     ```

   - **A process that logs progress** (`123/4567`, `42%`, JSON events): follow its log in the background.

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/bin/mbp tail crawl /tmp/crawl.log --group crawl \
       --pattern '(?P<done>\d+)/(?P<total>\d+)' --ok 'finished' --fail 'ERROR' --pid <pid>
     ```

   - **Steps you drive yourself** (a list of subtasks, a migration in batches): update as you go.

     ```bash
     ${CLAUDE_PLUGIN_ROOT}/bin/mbp set migrate --group db --done 3 --total 10 --text "batch 3: users"
     ${CLAUDE_PLUGIN_ROOT}/bin/mbp ok migrate --text "10 batches, 0 errors" --ttl 3600
     ```

   - **Anything else**: a feeder script that writes `$MBP_DIR/<id>.json` (schema below) is fine.
3. Tell the user in one line which task to look for in the menu.

## Rules

- Use `--group` for context and one task per parallel unit (journal, shard, service).
  Give the task a readable ID or pass `--title` for its display name.
- `--open` a log file or URL, so a click on the menu item shows details.
- Finish every task: `mbp ok` / `mbp fail` (or `wrap`/`tail` do it). A running task with no
  update for 10 minutes is marked as having no recent update, which is a signal, not a state to leave behind.
- `--ttl` on finished tasks keeps the menu clean; `mbp clear --finished` drops them now.
- Never put secrets into `--text`: the state dir is plain files.

## Task file

`$MBP_DIR` (default `~/.local/state/mbp`), one `<id>.json` per task:

```json
{"id": "kit", "title": "kit", "group": "pumpkins", "state": "running",
 "done": 326, "total": 403, "text": "crawl · ~5m left", "open": "/tmp/kit.log",
 "ttl": 3600, "updated": 1763895000}
```

`state`: `running` | `wait` | `ok` | `fail`. Write via a temp file + rename.
