#!/bin/bash
# One-time: send the demo sentence to the REAL AI provider and save the
# model's answer to Demo/config/ai-capture.json (replayed by every recording).
#
#   scripts/capture_demo_ai.sh                 # OpenAI, default model; asks for the key
#   SL_DEMO_PROVIDER=deepseek scripts/capture_demo_ai.sh
#   SL_DEMO_MODEL=gpt-6.2-sol scripts/capture_demo_ai.sh
#
# The key is typed hidden, only passed to this one test run, and never saved.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

PROVIDER="${SL_DEMO_PROVIDER:-openai}"
SENTENCE="$(python3 -c 'import json;print(json.load(open("Demo/config/demo_script.json"))["aiSentence"])')"
OUTPUT="$ROOT/Demo/config/ai-capture.json"

if [[ -z "${SL_DEMO_KEY:-}" ]]; then
  read -r -s -p "Paste your $PROVIDER API key (hidden), then press Return: " SL_DEMO_KEY
  echo
fi
[[ -n "$SL_DEMO_KEY" ]] || { echo "No key given; nothing done."; exit 1; }

DEVICE_ID="$(python3 "$ROOT/scripts/demo_pick_simulator.py")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Sending \"$SENTENCE\" to $PROVIDER (one request)…"
set +e
TEST_RUNNER_SL_DEMO_KEY="$SL_DEMO_KEY" \
TEST_RUNNER_SL_DEMO_PROVIDER="$PROVIDER" \
TEST_RUNNER_SL_DEMO_MODEL="${SL_DEMO_MODEL:-}" \
TEST_RUNNER_SL_DEMO_REGION="${SL_DEMO_REGION:-}" \
TEST_RUNNER_SL_DEMO_BASE_URL="${SL_DEMO_BASE_URL:-}" \
TEST_RUNNER_SL_DEMO_TEXT="$SENTENCE" \
TEST_RUNNER_SL_DEMO_OUTPUT="$OUTPUT" \
xcodebuild test -project SimpleLedger.xcodeproj -scheme SimpleLedger \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -derivedDataPath "$WORK/dd" -resultBundlePath "$WORK/result.xcresult" \
  -testLanguage en -testRegion SG \
  -only-testing:SimpleLedgerTests/DemoAICaptureTests > "$WORK/log.txt" 2>&1
STATUS=$?
set -e
unset SL_DEMO_KEY

grep "DEMO CAPTURE" "$WORK/log.txt" | sed 's/^.*DEMO CAPTURE: /  AI result: /' || true
if [[ $STATUS -ne 0 || ! -s "$OUTPUT" ]]; then
  echo "Capture failed. Last lines of the log:"
  grep -E "error|failed|Issue|Expectation" "$WORK/log.txt" | grep -v "SL_DEMO_KEY" | tail -15
  exit 1
fi
echo "Saved: $OUTPUT"
