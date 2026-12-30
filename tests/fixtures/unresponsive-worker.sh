#!/bin/sh
# Each test launches this immutable executable via a private symlink.
# Its inputs and PID belong to that link, never to the checkout.
set -eu
[ -L "$0" ] || exit 1
if [ "$1" = game-worker ] && [ -x "$0.worker" ]; then
    # Keep a real worker warm. Hold only the explicitly marked reply until
    # the test switches documents. Bound the wait if the test is interrupted.
    "$0.worker" "$@" | while IFS= read -r reply; do
        if [ -f "$0.wait" ]; then
            : > "$0.held"
            attempts=0
            while [ -f "$0.wait" ] && [ "$attempts" -lt 300 ]; do
                /bin/sleep 0.01
                attempts=$((attempts + 1))
            done
        fi
        printf '%s\n' "$reply"
    done
    exit 0
fi
[ -f "$0.reply" ] || exit 1
if [ "$1" = game-worker ]; then
    IFS= read -r request
    if [ -f "$0.pid" ]; then
        printf '%s\n' "$request" > "$0.restored"
        cat "$0.reply"
        exit 0
    fi
    cat "$0.reply"
    IFS= read -r request
fi
echo $$ > "$0.pid"
case "$0" in
    */stop) kill -STOP $$ ;;
    */ignore) trap '' TERM ;;
    *) exit 1 ;;
esac
exec /bin/sleep 15
