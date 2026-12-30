#!/bin/sh
# Each test launches this immutable executable via a private symlink.
# Its inputs and PID belong to that link, never to the checkout.
set -eu
[ -L "$0" ] && [ -f "$0.reply" ] || exit 1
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
