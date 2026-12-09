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
# Drop anything a paste may add around the key (spaces, line breaks,
# bracketed-paste markers), then show only its start, end and length so it can
# be compared with the key list on the provider's website.
SL_DEMO_KEY="$(printf '%s' "$SL_DEMO_KEY" | sed -e 's/\x1b//g' -e 's/\[20[01]~//g' | tr -d '[:space:]')"
PREFIX="${SL_DEMO_KEY:0:8}"; [[ "$PREFIX" == sk-proj* ]] || PREFIX="${SL_DEMO_KEY:0:3}"
echo "Key received: ${PREFIX}…${SL_DEMO_KEY: -4} (${#SL_DEMO_KEY} characters)"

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
  echo "Capture failed; nothing was saved."
  REASON="$(grep -o 'Caught error: [^ ]*' "$WORK/log.txt" | head -1 | sed 's/Caught error: //')"
  case "$REASON" in
    .authenticationFailed|.invalidCredentials) echo "Reason: the API key was rejected. Check the key and try again." ;;
    .modelUnavailable|.unsupportedModel) echo "Reason: the model name is not available for this key (try SL_DEMO_MODEL=...)." ;;
    .rateLimited|.insufficientBalance) echo "Reason: the AI account has no quota or is rate-limited." ;;
    .networkUnavailable|.timedOut) echo "Reason: could not reach the AI service (network)." ;;
    "") echo "Reason unknown. Build or test messages:"; grep -E "error:|✘" "$WORK/log.txt" | tail -8 ;;
    *) echo "Reason: $REASON" ;;
  esac
  exit 1
fi
echo "Saved: $OUTPUT"
