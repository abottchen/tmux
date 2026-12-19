#!/usr/bin/env bash
# Bound in .tmux.conf (prefix S, prefix C-s). Types the path of the newest
# Windows screenshot(s) into a pane, for Claude Code to read. If the pane is
# running ssh, the files are copied to ~/shots on that host first, so the path
# works there.
#
# Usage: tmux-send-screenshot.sh <pane_id> [count]
#
# The screenshot folder is the tmux option @screenshot_dir, or else the
# Windows Pictures\Screenshots folder (where Win+Shift+S saves) as seen from WSL.

pane=$1
count=${2:-1}

msg() { tmux display-message -d 4000 "screenshot: $*"; }

[ -n "$pane" ] || exit 1
case "$count" in
  ''|*[!0-9]*|0) msg "count must be a positive number, not '$count'"; exit 1 ;;
esac

dir=$(tmux show -gqv @screenshot_dir)
if [ -z "$dir" ]; then
  for d in "/mnt/c/Users/$USER/Pictures/Screenshots" \
           "/mnt/c/Users/$USER/OneDrive/Pictures/Screenshots"; do
    [ -d "$d" ] && { dir=$d; break; }
  done
fi
[ -d "$dir" ] || { msg "no screenshot folder; set @screenshot_dir"; exit 1; }

# Newest $count, oldest first so they read in the order they were taken.
mapfile -t files < <(
  find "$dir" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' \) \
    -printf '%T@ %p\n' | sort -n | tail -n "$count" | cut -d' ' -f2-
)
[ "${#files[@]}" -gt 0 ] || { msg "no screenshots in $dir"; exit 1; }

age=$(( $(date +%s) - $(stat -c %Y "${files[-1]}") ))
if [ "$age" -lt 3600 ]; then when="$((age / 60))m ago"
elif [ "$age" -lt 172800 ]; then when="$((age / 3600))h ago"
else when="$((age / 86400)) days ago"
fi

# The pane's foreground ssh, if any (a '+' in STAT marks the foreground group).
tty=$(tmux display -p -t "$pane" '#{pane_tty}')
sshpid=$(ps -t "${tty#/dev/}" -o pid=,stat=,comm= 2>/dev/null |
  awk '$2 ~ /\+/ && $3 == "ssh" { print $1; exit }')

if [ -z "$sshpid" ]; then
  # Local pane: the files are already reachable, so type the WSL paths.
  text=
  for f in "${files[@]}"; do text+="'$f' "; done
  tmux send-keys -t "$pane" -l -- "$text"
  msg "${#files[@]} local path(s), newest from $when"
  exit 0
fi

# Rebuild the destination and the options that change where ssh connects from
# the running ssh's own argv, so ~/.ssh/config, ports and jump hosts still apply.
# Everything else (-t, -L forwards, the remote command) is dropped.
mapfile -d '' -t argv < "/proc/$sshpid/cmdline"
opts=()
dest=
i=1
while [ "$i" -lt "${#argv[@]}" ]; do
  a=${argv[i]}
  case "$a" in
    -[FiJlop]) opts+=("$a" "${argv[i+1]}"); i=$((i + 2)); continue ;;
    -[BbcDEeILmOPQRSWw]) i=$((i + 2)); continue ;;  # takes a value we don't need
    -[FiJlop]?*) opts+=("$a") ;;                     # value attached, e.g. -p2222
    --) dest=${argv[i+1]}; break ;;
    -*) ;;                                            # flags like -t, -A, -v
    *) dest=$a; break ;;
  esac
  i=$((i + 1))
done
[ -n "$dest" ] || { msg "couldn't find the ssh host in: ${argv[*]}"; exit 1; }
host=${dest#*@}

# Stage under tidy names (the Windows ones have spaces), then send them all in
# one connection with tar. -h stores the files, not the symlinks.
stage=$(mktemp -d) || exit 1
trap 'rm -rf "$stage"' EXIT
names=()
for f in "${files[@]}"; do
  ext=${f##*.}
  base="shot-$(date -r "$f" +%Y%m%d-%H%M%S)"
  name="$base.${ext,,}"
  n=2
  while [ -e "$stage/$name" ]; do name="$base-$n.${ext,,}"; n=$((n + 1)); done
  ln -s "$f" "$stage/$name"
  names+=("$name")
done

# Old shots are pruned on each send, so ~/shots doesn't grow forever.
rdir=$(tar -C "$stage" --mode=644 -chf - "${names[@]}" |
  ssh -o BatchMode=yes -o ConnectTimeout=5 "${opts[@]}" "$dest" \
    'mkdir -p ~/shots && tar -C ~/shots -xmf - &&
     find ~/shots -maxdepth 1 -name "shot-*" -mtime +7 -delete; cd ~/shots && pwd' \
    2>"$stage/err")
if [ -z "$rdir" ]; then
  msg "upload to $host failed: $(head -c 200 "$stage/err" | tr '\n' ' ')"
  exit 1
fi

text=
for name in "${names[@]}"; do text+="$rdir/$name "; done
tmux send-keys -t "$pane" -l -- "$text"
msg "${#names[@]} sent to $host, newest from $when"
