#!/bin/bash
# Records the demo video in one go:
#   scripts/record_demo.sh
# Steps: pick and boot the simulator → clean status bar → build → record the
# screen while the demo UI test runs → stop recording → make the final files
# (scripts/make_demo_video.py). Outputs land in Demo/.
# Optional: DEMO_DEVICE="iPhone 18 Pro Max" scripts/record_demo.sh
#           DEMO_AI_CAPTURE_FILE=/path/other-capture.json (default Demo/config/ai-capture.json)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/Demo"
BUILD="$OUT/.build"
mkdir -p "$OUT"
CAPTURE="${DEMO_AI_CAPTURE_FILE:-$OUT/config/ai-capture.json}"

say() { printf '\n▶ %s\n' "$1"; }
fail() { printf '\n✖ %s\n' "$1" >&2; exit 1; }

command -v ffmpeg >/dev/null || fail "ffmpeg is not installed. Install it once with:  brew install ffmpeg"
[[ -s "$CAPTURE" ]] || fail "No captured AI answer yet. Run once first:  scripts/capture_demo_ai.sh"

say "1/6 Simulator"
UDID="$(python3 "$ROOT/scripts/demo_pick_simulator.py")"
NAME="$(xcrun simctl list devices | grep "$UDID" | sed -E 's/^ *(.*) \([0-9A-F-]{36}\).*$/\1/' | head -1)"
echo "Using $NAME ($UDID)"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
# Keep first-use keyboard tips ("slide to type") from popping up during recording.
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences KeyboardDidShowProductivityTutorial -bool true || true
xcrun simctl ui "$UDID" appearance light || true

say "2/6 Clean status bar (9:41, full battery and signal)"
restore() {
  xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1 || true
  [[ -n "${REC_PID:-}" ]] && kill -INT "$REC_PID" 2>/dev/null || true
}
trap restore EXIT
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100 --operatorName ""

say "3/6 Build (first time takes a few minutes)"
xcodebuild build-for-testing -project SimpleLedger.xcodeproj -scheme SimpleLedger \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$BUILD" > "$OUT/build.log" 2>&1 \
  || fail "Build failed. See Demo/build.log"

say "4/6 Recording + running the demo test"
rm -f "$OUT/raw.mp4" "$OUT/timeline.json"
xcrun simctl io "$UDID" recordVideo --codec="${DEMO_CODEC:-h264}" --force "$OUT/raw.mp4" 2> "$OUT/record.log" &
REC_PID=$!
for _ in $(seq 1 100); do
  grep -q "Recording started" "$OUT/record.log" 2>/dev/null && break
  sleep 0.1
done
grep -q "Recording started" "$OUT/record.log" || fail "Screen recording did not start. See Demo/record.log"

set +e
TEST_RUNNER_DEMO_TIMELINE="$OUT/timeline.json" \
TEST_RUNNER_DEMO_CONFIG="$OUT/config/demo_script.json" \
TEST_RUNNER_DEMO_AI_CAPTURE="$CAPTURE" \
xcodebuild test-without-building -project SimpleLedger.xcodeproj -scheme SimpleLedger \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$BUILD" \
  -resultBundlePath "$BUILD/demo-$(date +%s).xcresult" \
  -only-testing:SimpleLedgerUITests/DemoRecordingTests/testDemoFlow > "$OUT/test.log" 2>&1
TEST_STATUS=$?
set -e

say "5/6 Stop recording"
kill -INT "$REC_PID"
wait "$REC_PID" 2>/dev/null || true
REC_PID=""
xcrun simctl status_bar "$UDID" clear || true

if [[ $TEST_STATUS -ne 0 || ! -s "$OUT/timeline.json" ]]; then
  echo
  echo "The demo test failed. Where it stopped:"
  grep -o "DEMO STEP[^\"]*" "$OUT/test.log" | head -3 || echo "  (no step message; see Demo/test.log)"
  echo "Watch the raw recording to see the screen at that moment: Demo/raw.mp4"
  echo "Full log: Demo/test.log"
  exit 1
fi

say "6/6 Making the final video, GIF, poster and captions"
python3 "$ROOT/scripts/make_demo_video.py"
