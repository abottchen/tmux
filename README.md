# tmux config

My tmux 3.x config (tested on 3.4), plus a status-bar marker showing what
Claude Code is doing in each window.

## Install

```sh
git clone https://github.com/abottchen/tmux.git ~/projects/tmux
ln -s ~/projects/tmux/.tmux.conf ~/.tmux.conf
tmux source-file ~/.tmux.conf    # if tmux is already running
```

Mouse-drag selections go to the Windows clipboard through `wl-copy` (WSLg)
when it's installed. Without it, tmux's default binding copies to the tmux
buffer and `set-clipboard on` passes the selection to the terminal (OSC 52).

## Claude Code activity marker

Each window in the status bar gets a marker when a Claude Code session in it
needs tracking:

| Marker     | Meaning                                                     |
|------------|-------------------------------------------------------------|
| `●` yellow | Claude is working                                           |
| `✓` green  | Claude finished its turn and is waiting for your next prompt |
| `!` red    | Claude is blocked on you: a permission prompt or a question |

When a window has several Claude panes, the most urgent marker is shown
(`!` over `✓` over `●`).

### How it works

Claude Code hooks call `claude-tmux-state.sh <state>`. The script sets the
pane option `@claude_state` on `$TMUX_PANE`, and the `@claude_ind` format in
`.tmux.conf` reads it from every pane in the window. The script does nothing
outside tmux.

| Hook event                       | State   |
|----------------------------------|---------|
| `SessionStart`, `SessionEnd`     | `clear` |
| `UserPromptSubmit`, `PostToolUse` | `busy` (`PostToolUse` also covers resuming after a permission prompt) |
| `PermissionRequest`, `Notification`, `PreToolUse` on `AskUserQuestion` | `attn` |
| `Stop`, `StopFailure` (turn ended by an API error) | `done` |
| `Interrupt` (Esc, or denying a permission prompt) | `done` |

`Stop` doesn't run when a turn is interrupted, and a denied permission prompt
ends the turn without `PostToolUse`; the `Interrupt` hook covers both. It needs
a Claude Code recent enough to have the `Interrupt` event (2.1.346 has it).

The `idle_prompt` notification (sent about 60s after a finished turn) is
ignored, so a finished turn stays `✓`. That filter uses `jq`. Without `jq`,
the marker turns from `✓` to `!` after about a minute.

### Setup

`claude-hooks.json` holds the hooks, pointing at
`~/projects/tmux/claude-tmux-state.sh`. This merges them into
`~/.claude/settings.json`, keeping any other hooks you have:

```sh
REPO=~/projects/tmux   # change if the repo lives elsewhere
f=~/.claude/settings.json
mkdir -p ~/.claude; [ -f "$f" ] || echo '{}' > "$f"
cp "$f" "$f.bak"
jq --arg s "$REPO/claude-tmux-state.sh" --slurpfile new "$REPO/claude-hooks.json" '
  # Drop earlier copies of these hooks, so re-running replaces them
  ((.hooks // {})
    | map_values(map(.hooks |= map(select(.command // "" | contains("claude-tmux-state.sh") | not)))
                 | map(select(.hooks | length > 0)))
    | with_entries(select(.value | length > 0))) as $kept
  | .hooks = reduce ($new[0].hooks | to_entries[]) as $e ($kept;
      .[$e.key] = ((.[$e.key] // []) + ($e.value
        | map(.hooks |= map(.command |= sub("^\\S+"; $s))))))
' "$f.bak" > "$f"
```

The previous file is kept as `settings.json.bak`. The merge is safe to re-run:
it first removes any hook whose command mentions `claude-tmux-state.sh`, then
adds the current set, so it's also how you pick up changes to
`claude-hooks.json` after a `git pull`. Then restart any running Claude
sessions, or open `/hooks` in each one, so they pick up the hooks.

### Limits

- The marker can lag by up to `status-interval` (2s).
- If a Claude process is killed outright (`kill -9`, terminal closed), no
  hook runs and the pane keeps its last marker until another Claude session
  starts in it.
- `✓` stays until your next prompt. Switching to the window doesn't clear it.

### WSL: Windows `claude.exe` inside tmux

The `run-shell` line in `.tmux.conf` adds `TMUX_PANE` to `WSLENV`, so Windows
programs started from a pane can see it, and it passes back to Linux when
they call `wsl.exe`. On other systems it does nothing useful and is harmless.

The Windows Claude needs its own hooks in
`C:\Users\<you>\.claude\settings.json`, using the same events as
`claude-hooks.json` but calling a Git Bash forwarder, e.g.
`~/.claude/hooks/tmux-state.sh busy`:

```bash
#!/bin/bash
# Forward Claude state to tmux in WSL; no-op outside a WSL tmux pane.
[ -n "$TMUX_PANE" ] || { cat >/dev/null; exit 0; }
MSYS_NO_PATHCONV=1 wsl.exe -d Ubuntu -e bash -c '"$HOME"/projects/tmux/claude-tmux-state.sh "$1"' _ "$1"
exit 0
```

Each hook adds about 120ms through `wsl.exe`, but only inside tmux. Shells
started before `WSLENV` was set won't pass `TMUX_PANE` along: start
PowerShell from a new tmux window, or
`export WSLENV="$WSLENV:TMUX_PANE"` first.

## pi activity marker

The same markers for the pi coding
agent, read from the pane option `@pi_state` (`busy`, `done`, `attn`) by the
`@pi_ind` format. A window with both Claude and pi shows Claude's marker
first. Nothing in this repo sets `@pi_state`; it is set by:

- `tmux-state.ts` in the pisetup repo, a pi extension that runs `tmux`
  directly;
- the llama-server repo's pi box (pi in Docker, started by `pi-docker.ps1`
  from a WSL tmux pane), which relays pi's state to the pane through
  `wsl.exe`. It relies on the `WSLENV` line above.

Where nothing sets it, the marker never shows.
