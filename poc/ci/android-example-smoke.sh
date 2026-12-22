#!/usr/bin/env bash
# Installs upstream's example app (example/android, built for x86_64) on the
# running emulator, starts it and keeps a screenshot and the log, then
# relaunches its activity with android-relaunch.sh.
#
#   android-example-smoke.sh <app-debug.apk> <output folder> <survive|record>
set -uo pipefail
apk="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
mode="$3"
pkg=dev.gpui.mobile.example

adb wait-for-device
# -g grants the runtime permissions up front, so no prompt covers the app.
adb install -r -g "$apk"
# Right after an install, Android may relaunch the new app's activity once
# (its asset paths change). Wait that out, so this first check is about a
# plain start.
sleep 20
adb logcat -c
adb shell am start -W -n "$pkg/dev.gpui.mobile.GpuiActivity"
sleep 30
# As in android-relaunch.sh: close a launcher's "isn't responding" dialog.
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null 2>&1
sleep 1
adb exec-out screencap -p > "$out/example-launch.png"
adb logcat -d -v time > "$out/example-logcat-launch.txt"
if ! adb shell pidof "$pkg" > /dev/null; then
  echo "example: not running after 30 s" | tee "$out/example-alive.txt"
  exit 1
fi
bash "$(dirname "$0")/android-relaunch.sh" "$pkg" "$out" "$mode"
