#!/usr/bin/env bash
# Relaunches the activity of a gpui-mobile app that is running on the emulator,
# and checks that the app opens its window again each time, in the same
# process:
#
# - font scale changes: Android recreates the activity for each one, since
#   fontScale is not in the manifest's configChanges;
# - an intent that clears the task: Android starts a new activity before it
#   destroys the old one;
# - "Don't keep activities": going home destroys the activity while the
#   process lives on, and starting the app creates a new one.
#
# After each step it adds a row to relaunch.txt: the process, how many windows
# the app has opened since the start (`invoking finish_launching callback` in
# its log), panics and crashes, the resumed activity, the memory (PSS), and the
# threads and open files of the process. Each step leaves a screenshot,
# relaunch-<n>.png, and the memory, relaunch-<n>-meminfo.txt.
#
# With `survive` it fails when a step does not bring the window back in the
# same process. With `record` it only records (for a build without the fix).
#
#   android-relaunch.sh <package> <output folder> <survive|record>
set -uo pipefail
pkg="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
mode="$3"
component="$pkg/dev.gpui.mobile.GpuiActivity"

pid=$(adb shell pidof "$pkg" | tr -d '\r')
if [ -z "$pid" ]; then
  echo "$pkg is not running" | tee "$out/relaunch.txt"
  exit 1
fi

# A larger log buffer, so that nothing of this run is dropped.
adb logcat -G 16M > /dev/null 2>&1 || true
adb logcat -c

# app_log_count <pattern>: lines matching <pattern> that the app's process
# has logged since the start.
app_log_count() {
  adb shell "logcat -d --pid=$pid | grep -cE '$1'" | tr -d '\r'
}

windows=0
failed=0
n=0
row='%-30s %6s %7s %7s %9s %7s %5s  %s\n'
# shellcheck disable=SC2059
printf "$row" step pid windows crashes pss_kb threads fds resumed > "$out/relaunch.txt"

# check <step> <windows expected> <front|home>
# Waits up to 60 s for the app to have opened <windows expected> windows, then
# records a row. Returns 1 when the step did not go as expected.
# A slow emulator's launcher often stops responding while it is in the
# background, and the system's dialog for it would cover the screenshot. The
# broadcast closes it as its "Wait" button would; the app is not touched.
close_error_dialogs() {
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null 2>&1
  sleep 1
}

check() {
  local step="$1" want="$2" where="$3" now seen crashes pss threads fds resumed ok=1 i
  for i in $(seq 60); do
    seen=$(app_log_count 'invoking finish_launching callback')
    [ "${seen:-0}" -ge "$want" ] && break
    sleep 1
  done
  # Time for the first frame.
  sleep 3
  close_error_dialogs
  n=$((n + 1))
  adb exec-out screencap -p > "$out/relaunch-$n.png"
  now=$(adb shell pidof "$pkg" | tr -d '\r')
  seen=$(app_log_count 'invoking finish_launching callback')
  crashes=$(app_log_count 'PANIC|Fatal signal|FATAL EXCEPTION')
  resumed=$(adb shell dumpsys activity activities | grep -m1 'topResumedActivity' |
    grep -oE '[A-Za-z0-9_.]+/[A-Za-z0-9_.]+' | head -1)
  if [ -n "$now" ]; then
    adb shell dumpsys meminfo "$pkg" > "$out/relaunch-$n-meminfo.txt" 2>&1
    pss=$(awk '/TOTAL PSS:/ {print $3; exit}' "$out/relaunch-$n-meminfo.txt")
    threads=$(adb shell cat "/proc/$now/status" | awk '/^Threads:/ {print $2}')
    fds=$(adb shell "run-as $pkg ls /proc/$now/fd 2> /dev/null | wc -l" | tr -d '\r ')
    [ "$fds" = 0 ] && fds=n/a
    # What the open files and the threads are, counted by kind (numbers in
    # names are replaced by N), to see what a relaunch leaves behind.
    adb shell "run-as $pkg ls -l /proc/$now/fd 2> /dev/null" | tr -d '\r' |
      awk 'NF > 2 {print $NF}' | sed -E 's/[0-9]+/N/g' | sort | uniq -c |
      sort -rn > "$out/relaunch-$n-fds.txt"
    adb shell ps -T -p "$now" | tr -d '\r' | awk 'NR > 1 {print $NF}' |
      sed -E 's/[0-9]+/N/g' | sort | uniq -c | sort -rn > "$out/relaunch-$n-threads.txt"
  fi
  # shellcheck disable=SC2059
  printf "$row" "$n. $step" "${now:--}" "${seen:--}" "${crashes:--}" "${pss:--}" \
    "${threads:--}" "${fds:--}" "${resumed:--}" | tee -a "$out/relaunch.txt"
  [ "$now" = "$pid" ] || ok=0
  [ "$seen" -ge "$want" ] || ok=0
  [ "$crashes" = 0 ] || ok=0
  if [ "$where" = front ]; then
    [ "$resumed" = "$component" ] || ok=0
  fi
  [ "$ok" = 1 ]
}

check "running" "$windows" front || failed=1

# Font scale changes: each one recreates the activity.
if [ "$failed" = 0 ]; then
  for scale in 1.15 1.0 1.15 1.0 1.15 1.0; do
    adb shell settings put system font_scale "$scale"
    windows=$((windows + 1))
    check "font scale $scale" "$windows" front || { failed=1; break; }
  done
fi
adb shell settings put system font_scale 1.0

# An intent that clears the task: the new activity starts before the old one
# is destroyed.
if [ "$failed" = 0 ]; then
  adb shell am start -W --activity-clear-task -n "$component" > /dev/null
  windows=$((windows + 1))
  check "intent clearing the task" "$windows" front || failed=1
fi

# "Don't keep activities": home destroys the activity, the process lives on.
if [ "$failed" = 0 ]; then
  destroyed=$(app_log_count 'MainEvent::Destroy')
  adb shell settings put global always_finish_activities 1
  adb shell input keyevent KEYCODE_HOME
  sleep 5
  if [ "$(app_log_count 'MainEvent::Destroy')" -gt "$destroyed" ]; then
    check "home, activity destroyed" "$windows" home || failed=1
    if [ "$failed" = 0 ]; then
      adb shell am start -W -n "$component" > /dev/null
      windows=$((windows + 1))
      check "started again" "$windows" front || failed=1
    fi
  else
    echo "home: the activity was not destroyed (the setting did not apply); skipped" |
      tee -a "$out/relaunch.txt"
    adb shell am start -W -n "$component" > /dev/null
  fi
  adb shell settings put global always_finish_activities 0
fi

adb logcat -d -v time --pid="$pid" > "$out/relaunch-logcat.txt"
adb logcat -d -v time > "$out/relaunch-logcat-all.txt"
{
  echo
  echo "first panics or crashes of the app:"
  grep -E 'PANIC|Fatal signal|FATAL EXCEPTION' "$out/relaunch-logcat.txt" | head -5
  # Kinds of open files and threads whose count changed from step 1 to the
  # last step: "<step 1> -> <last> <kind>".
  for what in fds threads; do
    if [ "$n" -gt 1 ] && [ -f "$out/relaunch-1-$what.txt" ] && [ -f "$out/relaunch-$n-$what.txt" ]; then
      echo "$what that changed from step 1 to step $n:"
      join -a1 -a2 -e 0 -o 0,1.1,2.1 -1 2 -2 2 \
        <(awk '{print $1, $2}' "$out/relaunch-1-$what.txt" | sort -k2) \
        <(awk '{print $1, $2}' "$out/relaunch-$n-$what.txt" | sort -k2) |
        awk '$2 != $3 {print "  " $2 " -> " $3 "  " $1}'
    fi
  done
  echo "mode: $mode, failed: $failed"
} | tee -a "$out/relaunch.txt"
if [ "$mode" = survive ] && [ "$failed" != 0 ]; then
  exit 1
fi
exit 0
