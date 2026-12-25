#!/usr/bin/env bash
# Temporary: runs the WebKit tests and records what every process does if the first one stalls.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
out="$RUNNER_TEMP/diag"
mkdir -p "$out"
log="$out/test.log"

SIM_UDID="$(xcrun simctl list devices available | grep -E 'iPhone' | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1)"
export SIM_UDID
# Booted here, so test-ios.sh leaves the Simulator running and its log can be read afterwards.
xcrun simctl boot "$SIM_UDID"

snapshot() {
  local tag="$1" pid
  uptime >"$out/$tag-top.txt"
  ps -axo pid,ppid,%cpu,etime,stat,comm -r | head -60 >>"$out/$tag-top.txt"
  for pid in $(pgrep -x xctest) $(pgrep -f 'com.apple.WebKit') $(pgrep -f 'CoreSimulator.*(runningboardd|webprivacyd|mobileassetd)'); do
    sudo sample "$pid" 3 -mayDie -file "$out/$tag-sample-$pid.txt" >/dev/null 2>&1
  done
  sudo spindump -notarget 5 10 -file "$out/$tag-spindump.txt" >/dev/null 2>&1
}

watch_for_stall() {
  until grep -q 'testClearAllRevokes.*started' "$log" 2>/dev/null; do sleep 1; done
  sleep 45
  if grep -q 'testClearAllRevokes.*passed' "$log"; then
    echo "no stall" >"$out/result.txt"
    return
  fi
  echo "stalled" >"$out/result.txt"
  snapshot at045s
  sleep 150
  grep -q 'testClearAllRevokes.*passed' "$log" || snapshot at240s
}

watch_for_stall &
watcher=$!
/bin/bash scripts/test-ios.sh MailRenderer -only-testing:MailRendererTests/DarkModeWebViewTests >"$log" 2>&1
status=$?
kill "$watcher" 2>/dev/null
sudo chmod -R a+rX "$out"
xcrun simctl spawn "$SIM_UDID" log show --last 20m --style compact \
  --predicate 'process == "xctest" OR process == "runningboardd" OR process CONTAINS "webprivacy" OR process CONTAINS "WebKit"' \
  >"$out/simulator.log" 2>&1
cat "$out/result.txt"
grep -E 'ROOKDIAG|DarkModeWebViewTests.*(started|passed)|error:' "$log" | cut -c1-220
exit "$status"
