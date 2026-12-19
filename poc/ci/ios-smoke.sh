#!/usr/bin/env bash
# Runs the PoC's two simulator builds one after the other on a booted iPhone
# simulator, and keeps a screenshot, the memory and the console of each:
# `with-assets` starts with `set_app_callback_with_assets(egpui::Assets, ..)`,
# `no-assets` with `set_app_callback(..)`.
#
#   ios-smoke.sh <with-assets .app> <no-assets .app> <output folder>
set -uo pipefail
app_with="$1"
app_without="$2"
mkdir -p "$3"
out="$(cd "$3" && pwd)"
bundle=io.github.fourrtofl.gasho.gpuipoc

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
xcrun simctl bootstatus "$udid" -b
xcrun simctl list devices | grep "$udid" > "$out/ios-device.txt"
xcrun simctl list runtimes | grep -i ios >> "$out/ios-device.txt"

status=0
run() {
  local name="$1" app="$2"
  xcrun simctl install "$udid" "$app"
  local launch pid
  launch=$(xcrun simctl launch --terminate-running-process \
    --stdout="$out/ios-$name-stdout.log" --stderr="$out/ios-$name-stderr.log" \
    "$udid" "$bundle")
  echo "$launch"
  pid="${launch##*: }"
  sleep 25
  xcrun simctl io "$udid" screenshot "$out/ios-$name.png"
  footprint "$pid" > "$out/ios-$name-footprint.txt" 2>&1 || true
  if ps -p "$pid" > /dev/null; then
    echo "$name: running (pid $pid)" | tee "$out/ios-$name-alive.txt"
  else
    echo "$name: exited" | tee "$out/ios-$name-alive.txt"
    status=1
  fi
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  xcrun simctl uninstall "$udid" "$bundle"
}
run with-assets "$app_with"
run no-assets "$app_without"
exit $status
