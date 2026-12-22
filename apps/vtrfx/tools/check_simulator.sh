#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
EV="$PWD/docs/release/evidence"
SIM="${1:?Pass the UDID of an isolated booted FrameFerry-MVP simulator}"
xcrun simctl list devices | grep -F "FrameFerry-MVP ($SIM) (Booted)" >/dev/null
# Only supply synthetic files to the test runner in the named simulator.
(
  for i in $(seq 1 240); do
    APP_DATA=$(xcrun simctl get_app_container "$SIM" com.vtrfx.lite data 2>/dev/null || true)
    ROOT="$APP_DATA/Library/Application Support"
    if [[ -n "$APP_DATA" && -f "$ROOT/Checks/ready" ]]; then
      mkdir -p "$ROOT/Ferry/fixtures"
      cp "$EV/media/portrait-hevc.mp4" "$ROOT/Ferry/fixtures/"
      cp -R "$EV/hls/mpegts" "$EV/hls/fmp4" "$EV/hls/master.m3u8" "$ROOT/Ferry/fixtures/"
      touch "$ROOT/Checks/seeded"
      for j in $(seq 1 180); do
        if [[ -f "$ROOT/Checks/receive" && ! -f "$ROOT/Checks/sent" ]]; then
          GROUP=$(xcrun simctl get_app_container "$SIM" com.vtrfx.lite group.com.vtrfx.lite)
          ITEM="$GROUP/Inbox/$(uuidgen)"
          mkdir -p "$ITEM"
          cp "$EV/media/portrait-avc.mp4" "$ITEM/Incoming.mp4"
          touch "$ROOT/Checks/sent"
        fi
        if [[ -f "$ROOT/Checks/finished" ]]; then
          mkdir -p "$EV/simulator"
          cp "$ROOT"/Checks/*.png "$EV/simulator/"
          cp "$ROOT"/Outputs/*.mp4 "$EV/simulator/"
          touch "$ROOT/Checks/saved"
          exit 0
        fi
        sleep 0.5
      done
      exit 1
    fi
    sleep 1
  done
  exit 1
) &
helper=$!
trap 'kill "$helper" 2>/dev/null || true' EXIT
flutter test --no-pub integration_test/flow_test.dart -d "$SIM" -r expanded | tee "$EV/sim-flow.log"
wait "$helper"
trap - EXIT
