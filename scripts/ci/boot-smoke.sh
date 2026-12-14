#!/usr/bin/env bash
# Boot smoke test for CI: starts the real server (`node app.js`) against the
# PostgreSQL in DATABASE_URL, twice, and checks one database round trip
# through HTTP each time.
#
# Boot 1 runs initDb() on an empty database; boot 2 runs it again over the
# tables boot 1 created (initDb must be re-runnable). Each boot:
#   1. waits for GET /health,
#   2. POST /api/v1/feedback -> 204, then checks with SQL that the row is there,
#   3. DELETE /api/v1/devices/:deviceId/data -> 204, then checks it is gone,
#   4. stops the server and checks its log for a database init failure.
# Neither route calls the weather provider or APNs, so no keys are needed.
#
# Needs: DATABASE_URL, curl, psql. Run from the repository root.
set -euo pipefail

: "${DATABASE_URL:?DATABASE_URL must point at a disposable PostgreSQL database}"
SERVER_PORT="${PORT:-3000}"
BASE_URL="http://127.0.0.1:${SERVER_PORT}"
HEALTH_WAIT_SECONDS=30
SERVER_LOG_DIRECTORY="$(mktemp -d)"
SERVER_PROCESS_ID=""

stop_server() {
  if [[ -n "${SERVER_PROCESS_ID}" ]] && kill -0 "${SERVER_PROCESS_ID}" 2>/dev/null; then
    kill "${SERVER_PROCESS_ID}"
    wait "${SERVER_PROCESS_ID}" 2>/dev/null || true
  fi
  SERVER_PROCESS_ID=""
}
trap stop_server EXIT

fail() {
  echo "boot smoke FAILED: $*" >&2
  for server_log_file in "${SERVER_LOG_DIRECTORY}"/*.log; do
    [[ -f "${server_log_file}" ]] || continue
    echo "--- last lines of ${server_log_file##*/} ---" >&2
    tail -n 40 "${server_log_file}" >&2
  done
  exit 1
}

count_suggestions_for() {
  psql "${DATABASE_URL}" --no-psqlrc --tuples-only --no-align --quiet \
    --command "SELECT count(*) FROM suggestions WHERE device_id = '$1'"
}

run_boot() {
  local boot_name="$1"
  local device_id="$2"
  local server_log_file="${SERVER_LOG_DIRECTORY}/${boot_name}.log"

  echo "== ${boot_name}: starting node app.js"
  PORT="${SERVER_PORT}" node app.js >"${server_log_file}" 2>&1 &
  SERVER_PROCESS_ID=$!

  local waited_seconds=0
  until curl --silent --fail "${BASE_URL}/health" >/dev/null; do
    if ! kill -0 "${SERVER_PROCESS_ID}" 2>/dev/null; then
      fail "${boot_name}: the server exited before answering /health"
    fi
    if (( waited_seconds >= HEALTH_WAIT_SECONDS )); then
      fail "${boot_name}: /health did not answer within ${HEALTH_WAIT_SECONDS} s"
    fi
    sleep 1
    waited_seconds=$((waited_seconds + 1))
  done
  echo "${boot_name}: /health answered after about ${waited_seconds} s"

  local feedback_status
  feedback_status=$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --request POST "${BASE_URL}/api/v1/feedback" \
    --header 'Content-Type: application/json' \
    --data "{\"deviceId\":\"${device_id}\",\"message\":\"boot smoke\",\"appVersion\":\"ci\",\"build\":\"0\",\"iosVersion\":\"0\",\"kind\":\"suggestion\"}")
  [[ "${feedback_status}" == "204" ]] || fail "${boot_name}: POST /api/v1/feedback answered ${feedback_status}, expected 204"
  [[ "$(count_suggestions_for "${device_id}")" == "1" ]] || fail "${boot_name}: the feedback row is not in the database"
  echo "${boot_name}: feedback stored (204, 1 row)"

  local erase_status
  erase_status=$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --request DELETE "${BASE_URL}/api/v1/devices/${device_id}/data")
  [[ "${erase_status}" == "204" ]] || fail "${boot_name}: DELETE /api/v1/devices/:deviceId/data answered ${erase_status}, expected 204"
  [[ "$(count_suggestions_for "${device_id}")" == "0" ]] || fail "${boot_name}: the erase left the feedback row behind"
  echo "${boot_name}: erase removed it (204, 0 rows)"

  stop_server
  if grep --quiet 'database init failed' "${server_log_file}"; then
    fail "${boot_name}: the server logged a database init failure"
  fi
  grep --quiet 'time-it listening on port' "${server_log_file}" \
    || fail "${boot_name}: the server never logged that it was listening"
}

run_boot "first-boot" "0c1d2e3f-4a5b-4c6d-8e7f-0a1b2c3d4e5f"
run_boot "second-boot" "6a7b8c9d-0e1f-4a2b-8c3d-4e5f6a7b8c9d"

table_count=$(psql "${DATABASE_URL}" --no-psqlrc --tuples-only --no-align --quiet --command \
  "SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name IN ('devices', 'notification_state', 'suggestions')")
[[ "${table_count}" == "3" ]] || fail "expected the three project tables, found ${table_count}"
echo "boot smoke passed: two boots, initDb re-run, feedback and erase round trips"
