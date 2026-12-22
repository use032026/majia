#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
SIM=${1:?FrameFerry-Native UDID}
CMD=${2:?XCTest input}
TITLE=${3:-}
xcrun simctl list devices | grep -F "FrameFerry-Native ($SIM) (Booted)" >/dev/null
ROOT=$(xcrun simctl get_app_container "$SIM" com.vtrfx.lite.NativeUI.xctrunner data)/Documents
LOG=docs/release/evidence/native-ui
printf '%s\t%s\n' "$TITLE" "$CMD" >> "$LOG/actions.txt"
echo -n "$CMD" > "$ROOT/input"
mv "$ROOT/input" "$ROOT/request"
if [[ "$CMD" == end ]]; then exit; fi
for x in {1..200}; do
 if test -f "$ROOT/response"; then
   mv "$ROOT/response" "$ROOT/last"
   if [[ "$CMD" == *tree* ]]; then cat "$ROOT/screen.txt"; fi
   if [[ -n "$TITLE" ]]; then
     sleep 0.6
     xcrun simctl io "$SIM" screenshot "$LOG/$TITLE.png"
   fi
   exit 0
 fi
 sleep .1
done
exit 1
