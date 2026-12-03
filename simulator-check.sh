#!/usr/bin/env bash
# Build the app and its tests, start the Connect IQ simulator, run the tests,
# then launch the app. Everything is logged to bin/simulator-check.log.
set -uo pipefail
cd "$(dirname "$0")"
mkdir -p bin
LOG=bin/simulator-check.log
: > "$LOG"
log() { echo "$@" | tee -a "$LOG"; }

CIQ_HOME="$HOME/Library/Application Support/Garmin/ConnectIQ"
if [ -z "${CONNECT_IQ_SDK_HOME:-}" ] && [ -f "$CIQ_HOME/current-sdk.cfg" ]; then
  CONNECT_IQ_SDK_HOME="$(tr -d '\r\n' < "$CIQ_HOME/current-sdk.cfg")"
fi
DEVELOPER_KEY="${DEVELOPER_KEY:-$HOME/.config/garmin-connectiq/meteo-swiss-quatix8/developer_key.der}"
log "SDK: ${CONNECT_IQ_SDK_HOME:-not found}"
log "Key file present: $([ -f "$DEVELOPER_KEY" ] && echo yes || echo no)"
[ -n "${CONNECT_IQ_SDK_HOME:-}" ] && [ -x "$CONNECT_IQ_SDK_HOME/bin/monkeyc" ] || { log "ERROR: set CONNECT_IQ_SDK_HOME"; exit 1; }
[ -f "$DEVELOPER_KEY" ] || { log "ERROR: set DEVELOPER_KEY"; exit 1; }
BIN="$CONNECT_IQ_SDK_HOME/bin"

log "== Build app"
"$BIN/monkeyc" -f monkey.jungle -d fenix847mm -o bin/MeteoSwissWeather.prg \
  -y "$DEVELOPER_KEY" -w >> "$LOG" 2>&1; APP=$?
log "app build exit: $APP"
log "== Build tests"
"$BIN/monkeyc" -f monkey.jungle -d fenix847mm -o bin/MeteoSwissWeather-test.prg \
  -y "$DEVELOPER_KEY" -t >> "$LOG" 2>&1; TEST=$?
log "test build exit: $TEST"
[ $APP -eq 0 ] && [ $TEST -eq 0 ] || { log "BUILD FAILED"; exit 1; }

log "== Start simulator"
open "$BIN/ConnectIQ.app"
sleep 8
log "== Run tests"
"$BIN/monkeydo" bin/MeteoSwissWeather-test.prg fenix847mm -t >> "$LOG" 2>&1
log "tests exit: $?"
log "== Launch app"
"$BIN/monkeydo" bin/MeteoSwissWeather.prg fenix847mm >> "$LOG" 2>&1 &
sleep 3
log "DONE: app launched in the simulator"
