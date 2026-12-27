#!/bin/bash
# Opens the built app and checks that it starts receiving, and stops when the app goes away.
# Usage: mac/smoke-test.sh "<path to PurrKeep Helper.app>"
set -euo pipefail
binary="$1/Contents/MacOS/PurrKeep Helper"
# 401 means the helper is up and turning away a stranger.
status() { curl -sk --max-time 2 -o /dev/null -w '%{http_code}' https://127.0.0.1:7877/v1/info || true; }
wait_for() { for _ in $(seq 40); do [ "$(status)" = "$1" ] && return; sleep 0.5; done; echo "expected $1, got $(status)"; exit 1; }

[ "$(status)" = 000 ] || { echo "something is already using port 7877"; exit 1; }
"$binary" &
app=$!
wait_for 401
sleep 2
kill -0 $app || { echo "the app crashed"; exit 1; }
kill -9 $app
wait_for 000
echo "The app starts the helper, and the helper stops with the app."
