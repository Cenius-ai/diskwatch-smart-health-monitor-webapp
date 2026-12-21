#!/usr/bin/env bash
# End-to-end smoke run against a running Diskwatch instance.
#
#   ./zig-out/bin/diskwatch &     # or: sh start.sh
#   sh scripts/smoke.sh           # BASE_URL defaults to http://127.0.0.1:8080
#
# Signs in, lists drives, opens the failing drive, switches the chart to 7d,
# edits an attribute threshold, creates a drive and deletes it again. Any
# unexpected status aborts with a non-zero exit naming the failing step.
set -eu
cd "$(dirname "$0")/.."

BASE_URL="${BASE_URL:-http://127.0.0.1:8080}"
OUT="$(mktemp)"
HDRS="$(mktemp)"
COOKIE=""
DRIVE_ID=""
CREATED_ID=""

cleanup() {
  if [ -n "${CREATED_ID}" ]; then
    curl -s -o /dev/null -H "cookie: ${COOKIE}" -X DELETE "${BASE_URL}/api/drives/${CREATED_ID}" || true
  fi
  rm -f "${OUT}" "${HDRS}"
}
trap cleanup EXIT

fail() {
  echo "FAIL [${1}]: ${2}" >&2
  exit 1
}

# expect_status <step> <expected code> <url> [method] [json body]
expect_status() {
  local step="$1" expected="$2" url="$3" method="${4:-GET}" body="${5:-}"
  local code
  if [ -n "${body}" ]; then
    code="$(curl -s -o "${OUT}" -D "${HDRS}" -w '%{http_code}' -H "cookie: ${COOKIE}" -X "${method}" \
      -H 'Content-Type: application/json' -d "${body}" "${url}")"
  else
    code="$(curl -s -o "${OUT}" -D "${HDRS}" -w '%{http_code}' -H "cookie: ${COOKIE}" -X "${method}" "${url}")"
  fi
  if [ "${code}" != "${expected}" ]; then
    fail "${step}" "expected HTTP ${expected} from ${method} ${url}, got ${code}: $(cat "${OUT}")"
  fi
  echo "ok   ${step}"
}

echo "diskwatch smoke: ${BASE_URL}"

expect_status "login page renders" 200 "${BASE_URL}/login"
expect_status "unauthenticated API is closed" 401 "${BASE_URL}/api/drives"
expect_status "demo credential signs in" 200 "${BASE_URL}/api/login" POST '{"email":"cenius@cenius.ai","password":"cenius"}'

TOKEN="$(sed -n 's/^set-cookie: dw_session=\([^;]*\);.*/\1/ip' "${HDRS}" | head -1)"
[ -n "${TOKEN}" ] || fail "demo credential signs in" "no dw_session cookie in the login response"
COOKIE="dw_session=${TOKEN}"

expect_status "signed-in overview renders" 200 "${BASE_URL}/"
expect_status "drive list" 200 "${BASE_URL}/api/drives"

DRIVE_ID="$(tr '{' '\n' < "${OUT}" | grep -m1 '"verdict":"failing"' | sed -n 's/.*"id":"\([a-f0-9]*\)".*/\1/p')"
[ -n "${DRIVE_ID}" ] || fail "find failing drive" "no drive with verdict failing in /api/drives"
echo "ok   failing drive found (${DRIVE_ID})"

expect_status "drive page renders" 200 "${BASE_URL}/drives/${DRIVE_ID}"
expect_status "drive detail" 200 "${BASE_URL}/api/drives/${DRIVE_ID}"

ATTR_LINE="$(tr '{' '\n' < "${OUT}" | grep -m1 '"smart_id":190')"
ATTRIBUTE_ID="$(printf '%s' "${ATTR_LINE}" | sed -n 's/.*"id":"\([a-f0-9]*\)".*/\1/p')"
CURRENT_THRESHOLD="$(printf '%s' "${ATTR_LINE}" | sed -n 's/.*"threshold":\([0-9]*\).*/\1/p')"
[ -n "${ATTRIBUTE_ID}" ] || fail "find attribute 190" "no SMART attribute with id 190"
NEW_THRESHOLD=$(( ${CURRENT_THRESHOLD:-40} + 1 ))
echo "ok   attribute 190 found (${ATTRIBUTE_ID}, threshold ${CURRENT_THRESHOLD:-40})"

expect_status "24h temperature window" 200 "${BASE_URL}/api/drives/${DRIVE_ID}/temperature?window=24h"
expect_status "7d temperature window" 200 "${BASE_URL}/api/drives/${DRIVE_ID}/temperature?window=7d"
expect_status "unknown window is rejected" 400 "${BASE_URL}/api/drives/${DRIVE_ID}/temperature?window=30d"

expect_status "threshold edit recomputes verdicts" 200 \
  "${BASE_URL}/api/drives/${DRIVE_ID}/attributes/${ATTRIBUTE_ID}" PUT "{\"threshold\":${NEW_THRESHOLD}}"
expect_status "out-of-range threshold rejected" 400 \
  "${BASE_URL}/api/drives/${DRIVE_ID}/attributes/${ATTRIBUTE_ID}" PUT '{"threshold":300}'

SERIAL="SMOKE-$(date +%s)"
expect_status "create a drive" 201 "${BASE_URL}/api/drives" POST \
  "{\"label\":\"Smoke bay\",\"model\":\"WD80EFAX\",\"serial\":\"${SERIAL}\",\"device_path\":\"/dev/sdz\",\"capacity_gb\":8000,\"temperature\":41}"
CREATED_ID="$(sed -n 's/.*"id":"\([a-f0-9]*\)".*/\1/p' "${OUT}" | head -1)"
[ -n "${CREATED_ID}" ] || fail "create a drive" "response contained no drive id"
expect_status "created drive reads back" 200 "${BASE_URL}/api/drives/${CREATED_ID}"
expect_status "created drive deletes" 204 "${BASE_URL}/api/drives/${CREATED_ID}" DELETE
expect_status "deleted drive is gone" 404 "${BASE_URL}/api/drives/${CREATED_ID}"
CREATED_ID=""

expect_status "sign out" 204 "${BASE_URL}/api/logout" POST

echo "diskwatch smoke: all steps passed"
