#!/bin/bash
# Drives pockterm's mosh client against a real mosh-server on this Mac
# (brew install mosh) and compares its screen, row by row, with tmux's
# own `capture-pane` of the same session. Ten rounds of random full-screen
# output per run, a socket swap (roaming) halfway, at 0%, 30% and 50% loss
# each way. Exit status is non-zero if any round didn't converge.
#
# The tmux server has its own socket name, so it never touches yours.
set -uo pipefail
cd "$(dirname "$0")"
SOCK=pockterm-mosh-interop
swift build -c release -q || exit 1
status=0
for loss in ${LOSSES:-0 0.3 0.5}; do
    set -- $(LANG=en_US.UTF-8 mosh-server new -i 127.0.0.1 -c 256 -- \
        "$(command -v tmux)" -L $SOCK -f /dev/null new -s interop 'zsh -f' 2>/dev/null | grep "MOSH CONNECT")
    [ -n "${3:-}" ] || { echo "mosh-server didn't start"; exit 1; }
    (sleep 1.5; env -u TMUX tmux -L $SOCK set -g status off) &
    .build/release/mosh-interop "$3" "$4" "$loss" "$SOCK" | grep -E "round|loss|row|roamed" || status=1
    env -u TMUX tmux -L $SOCK kill-server 2>/dev/null
done
exit $status
