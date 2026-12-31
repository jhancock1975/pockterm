#!/bin/bash
# Drives pockterm's mosh client against a real mosh-server on this Mac
# (brew install mosh) and compares its screen, row by row, with tmux's
# own `capture-pane` of the same session. Ten rounds of random full-screen
# output per run, a socket swap (roaming) halfway, at 0%, 30% and 50% loss
# each way. Runs alternate between ending by `exit` in the shell and by the
# client's shutdown(); either way mosh-server must be gone afterwards.
# Exit status is non-zero if any round didn't converge.
#
# Options, as environment variables: RESIZE=1 resizes while output is in
# flight; KEYBOARD=1 replays the phone's keyboard hide/show (52 columns,
# 32 <-> 54 rows), ANIMATE=1 through the in-between sizes; STATUS=1 keeps
# tmux's status line; SCROLLBACK=n gives the terminal scrollback;
# LONGLINES=1 prints lines several screens wide at the phone's size;
# STREAM=1 measures screen updates during steady output;
# LOSSES="0 0.3" picks the loss rates.
#
# SOCK=name lets several runs go side by side.
#
# The tmux server has its own socket name, so it never touches yours.
set -uo pipefail
cd "$(dirname "$0")"
SOCK=${SOCK:-pockterm-mosh-interop}
swift build -c release -q || exit 1
status=0
n=0
for loss in ${LOSSES:-0 0.3 0.5}; do
    n=$((n+1)); mode=exit; [ $((n % 2)) -eq 0 ] && mode=shutdown
    set -- $(LANG=en_US.UTF-8 mosh-server new -i 127.0.0.1 -c 256 -- \
        "$(command -v tmux)" -L $SOCK -f /dev/null new -s interop 'zsh -f' 2>/dev/null | grep "MOSH CONNECT")
    [ -n "${3:-}" ] || { echo "mosh-server didn't start"; exit 1; }
    [ "${STATUS:-0}" = 1 ] || (sleep 1.5; env -u TMUX tmux -L $SOCK set -g status off) &
    .build/release/mosh-interop "$3" "$4" "$loss" "$SOCK" $mode | grep -E "round|loss|row|roamed|exit|shutdown|resized|keyboard|longlines|flip|stream" || status=1
    sleep 1
    if pgrep -f "^mosh-server new -i 127.0.0.1 -c 256 -- .*-L $SOCK" >/dev/null; then
        echo "mosh-server still running after $mode"; status=1
        pkill -f "^mosh-server new -i 127.0.0.1 -c 256 -- .*-L $SOCK"
    else
        echo "mosh-server gone after $mode"
    fi
    env -u TMUX tmux -L $SOCK kill-server 2>/dev/null
done
exit $status
