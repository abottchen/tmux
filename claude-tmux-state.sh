#!/usr/bin/env bash
# Called from Claude Code hooks (see ~/.claude/settings.json) to record what
# the Claude session in this tmux pane is doing. .tmux.conf reads the pane
# option @claude_state to draw a marker next to the window name.
#
# Usage: claude-tmux-state.sh busy|done|attn|clear
#   busy  - Claude is working
#   done  - Claude finished its turn and is waiting for your next prompt
#   attn  - Claude is blocked on you (permission prompt, question)
#   clear - no Claude session (or a fresh one) in this pane
#
# Over ssh from a tmux pane (no tmux on this end), the state goes back as the
# pane title "claude:<state>", which .tmux.conf reads for panes running ssh.

input=$(cat)    # hook payload on stdin

state=$1
case "$state" in
  busy|done|attn|clear) ;;
  *) exit 0 ;;
esac

if [ -z "$TMUX_PANE" ]; then
  [ -n "$SSH_CONNECTION" ] || exit 0    # neither in tmux nor over ssh
  # ssh passes the local TERM along: only a tmux (or screen) pane on the far
  # end should have its title taken over.
  case "$TERM" in
    tmux*|screen*) ;;
    *) exit 0 ;;
  esac
fi

# The "idle" notification fires ~60s after a finished turn; that's already
# shown as "done", so don't escalate it to "attn".
if [ "$state" = attn ] && command -v jq >/dev/null 2>&1; then
  type=$(printf '%s' "$input" | jq -r '.notification_type // empty' 2>/dev/null)
  [ "$type" = idle_prompt ] && exit 0
fi

if [ -n "$TMUX_PANE" ]; then
  case "$state" in
    clear) tmux set-option -p -u -t "$TMUX_PANE" @claude_state ;;
    *) tmux set-option -p -t "$TMUX_PANE" @claude_state "$state" ;;
  esac 2>/dev/null
  tmux refresh-client -S 2>/dev/null
  exit 0
fi

# Hooks run without a controlling terminal (/dev/tty fails), so write to the
# terminal of the nearest ancestor that has one: the claude process.
pid=$PPID
tty=
for _ in 1 2 3 4 5 6 7 8; do
  [ -n "$pid" ] && [ "$pid" -gt 1 ] || exit 0
  tty=$(ps -o tty= -p "$pid" 2>/dev/null | tr -d ' ')
  case "$tty" in
    ''|'?') pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') ;;
    *) break ;;
  esac
done
case "$tty" in
  ''|'?') exit 0 ;;
esac
[ -c "/dev/$tty" ] && [ -w "/dev/$tty" ] || exit 0

title="claude:$state"
[ "$state" = clear ] && title=
# OSC 2 (set title): invisible, and one short write, so it can't land in the
# middle of one of Claude's screen updates.
printf '\033]2;%s\033\\' "$title" >"/dev/$tty" 2>/dev/null
exit 0
