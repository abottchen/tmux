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

input=$(cat)    # hook payload on stdin

[ -n "$TMUX_PANE" ] || exit 0    # not running under tmux

state=$1

# The "idle" notification fires ~60s after a finished turn; that's already
# shown as "done", so don't escalate it to "attn".
if [ "$state" = attn ] && command -v jq >/dev/null 2>&1; then
  type=$(printf '%s' "$input" | jq -r '.notification_type // empty' 2>/dev/null)
  [ "$type" = idle_prompt ] && exit 0
fi

case "$state" in
  clear) tmux set-option -p -u -t "$TMUX_PANE" @claude_state ;;
  busy|done|attn) tmux set-option -p -t "$TMUX_PANE" @claude_state "$state" ;;
  *) exit 0 ;;
esac 2>/dev/null

tmux refresh-client -S 2>/dev/null
exit 0
