#!/bin/bash
# Use a dedicated simulator with no personal CoCFX data.
set -eu
cd "$(dirname "$0")/.."
device="${1:?Simulator UDID required}"
name="${2:?Evidence directory required}"
folder="docs/release/evidence/$name"
mkdir -p "$folder"
out="$folder/run.log"
flutter test --no-pub -d "$device" integration_test/rounds_test.dart -r expanded > "$out" 2>&1 &
pid=$!
data=''
while kill -0 "$pid" 2>/dev/null; do
  if [[ -z "$data" ]] && grep -q 'CoCFX screen' "$out"; then
    data=$(xcrun simctl get_app_container "$device" local.rounds.cocfx data 2>/dev/null || true)
  fi
  if [[ -n "$data" && -d "$data/Library/Application Support/RoundEvidence" ]]; then
    rsync -a "$data/Library/Application Support/RoundEvidence/" "$folder/" || true
  fi
  sleep 0.35
done
status=0
wait "$pid" || status=$?
tail -34 "$out"
exit "$status"
