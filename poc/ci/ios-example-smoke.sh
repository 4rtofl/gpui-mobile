#!/usr/bin/env bash
# Starts upstream's example app (example/ios, unchanged) on a booted iPhone
# simulator and keeps a screenshot and its console, to see whether it opens
# its window.
#
#   ios-example-smoke.sh <GpuiExample.app> <output folder>
set -uo pipefail
app="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
bundle=dev.gpui.mobile.example

udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if "iOS" not in runtime:
        continue
    for device in devices[runtime]:
        if device["name"].startswith("iPhone"):
            print(device["udid"])
            sys.exit(0)
sys.exit(1)
')
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl list devices | grep "$udid" > "$out/example-device.txt"

xcrun simctl install "$udid" "$app"
launch=$(xcrun simctl launch --stdout="$out/example-stdout.log" --stderr="$out/example-stderr.log" "$udid" "$bundle")
echo "$launch"
pid="${launch##*: }"
sleep 30
xcrun simctl io "$udid" screenshot "$out/example.png"
if ps -p "$pid" > /dev/null; then
  echo "example: running (pid $pid)" | tee "$out/example-alive.txt"
else
  echo "example: exited" | tee "$out/example-alive.txt"
fi
tail -20 "$out/example-stderr.log"
