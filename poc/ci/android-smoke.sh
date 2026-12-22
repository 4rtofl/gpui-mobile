#!/usr/bin/env bash
# Installs the PoC's APK on the running emulator, starts it, and keeps what it
# shows: a screenshot, the memory, and the log. Fails if the app is not running
# after the wait.
#
# Then relaunches the activity with android-relaunch.sh, and fails if the app
# does not open its window again each time, in the same process. The table is
# in relaunch.txt.
#
#   android-smoke.sh <app-debug.apk> <output folder>
set -uo pipefail
apk="$1"
out="$2"
pkg=io.github.fourrtofl.gasho.gpuipoc
mkdir -p "$out"

adb wait-for-device
{
  echo "release: $(adb shell getprop ro.build.version.release)"
  echo "sdk: $(adb shell getprop ro.build.version.sdk)"
  echo "abi: $(adb shell getprop ro.product.cpu.abi)"
  echo "egl: $(adb shell getprop ro.hardware.egl)"
} > "$out/android-device.txt"

adb install -r "$apk"
# Right after an install, Android may relaunch the new app's activity once
# (its asset paths change). Wait that out, so this first check is about a
# plain start.
sleep 20
adb logcat -c
adb shell am start -W -n "$pkg/dev.gpui.mobile.GpuiActivity"
sleep 30
adb exec-out screencap -p > "$out/android-launch.png"
adb shell dumpsys meminfo "$pkg" > "$out/android-meminfo.txt" 2>&1
adb logcat -d -v time > "$out/android-logcat.txt"
grep -E 'gasho-poc|gpui|wgpu|FATAL|AndroidRuntime|DEBUG' "$out/android-logcat.txt" | tail -300 > "$out/android-logcat-poc.txt"

if adb shell pidof "$pkg" > "$out/android-pid.txt"; then
  echo "running: pid $(cat "$out/android-pid.txt")"
else
  echo "not running after 30 s" | tee "$out/android-pid.txt"
  exit 1
fi

# Relaunches: the app has to come back each time, in the same process.
bash "$(dirname "$0")/android-relaunch.sh" "$pkg" "$out" survive
