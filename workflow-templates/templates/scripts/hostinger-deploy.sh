#!/usr/bin/env bash
# Deploys the compose project to a Hostinger VPS through the Hostinger Docker Manager API, then waits for
# the result instead of reporting success as soon as the request is accepted.
#
# The compose file is sent as CONTENT, not as a GitHub URL, so Hostinger never has to read the (private)
# repository. On failure the script prints container states and the last log lines of each service.
#
# Inputs (environment): HOSTINGER_API_KEY, HOSTINGER_VM_ID, DEPLOY_ENV (KEY=VALUE lines).
# Optional: PROJECT_NAME (neuron), COMPOSE_FILE_PATH (docker-compose.yml), ACTION_TIMEOUT (300), HEALTH_TIMEOUT (240),
#           POLL_INTERVAL (5), HOSTINGER_API_URL, LOG_LINES (40).
set -euo pipefail

: "${HOSTINGER_API_KEY:?HOSTINGER_API_KEY is required}"
: "${HOSTINGER_VM_ID:?HOSTINGER_VM_ID is required}"
: "${DEPLOY_ENV:?DEPLOY_ENV is required}"
PROJECT="${PROJECT_NAME:-neuron}"
COMPOSE="${COMPOSE_FILE_PATH:-docker-compose.yml}"
ACTION_TIMEOUT="${ACTION_TIMEOUT:-300}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-240}"
INTERVAL="${POLL_INTERVAL:-5}"
LOG_LINES="${LOG_LINES:-40}"
API="${HOSTINGER_API_URL:-https://developers.hostinger.com}/api/vps/v1/virtual-machines/${HOSTINGER_VM_ID}"

# Responses may be a bare array or wrapped as {"data": [...]}; this jq prefix normalizes both.
JQ_ITEMS='def items: if type=="array" then . else (.data // []) end; items | '

# api METHOD PATH [JSON_BODY]: prints the response body, then the HTTP status on the last line.
api() {
  local args=(-sS -m 60 -w '\n%{http_code}' -X "$1" -H "Authorization: Bearer ${HOSTINGER_API_KEY}" -H 'Content-Type: application/json')
  [ -n "${3:-}" ] && args+=(-d "$3")
  curl "${args[@]}" "${API}$2" || printf '\n000'
}

split_response() { RESP_BODY="$(printf '%s' "$1" | sed '$d')"; RESP_CODE="$(printf '%s' "$1" | tail -n1)"; }

fail_with_message() {
  echo "$1 (HTTP ${RESP_CODE})" >&2
  # Only the API's own message is printed, never the request body (it contains secrets).
  printf '%s' "$RESP_BODY" | jq -r '.message // empty' >&2 2>/dev/null || true
}

print_containers() {
  split_response "$(api GET "/docker/${PROJECT}/containers")"
  if [ "$RESP_CODE" -ge 200 ] && [ "$RESP_CODE" -lt 300 ]; then
    printf '%s' "$RESP_BODY" | jq -r "${JQ_ITEMS}"'.[] | "  \(.name)\t\(.state)\t\(.health // "")\t\(.status)"' 2>/dev/null || true
  else
    echo "  (could not read containers, HTTP ${RESP_CODE})"
  fi
}

diagnostics() {
  echo "::group::Containers" >&2
  print_containers >&2
  echo "::endgroup::" >&2
  split_response "$(api GET "/docker/${PROJECT}/logs")"
  if [ "$RESP_CODE" -ge 200 ] && [ "$RESP_CODE" -lt 300 ]; then
    echo "::group::Service logs (last ${LOG_LINES} lines each)" >&2
    printf '%s' "$RESP_BODY" | jq -r --argjson n "$LOG_LINES" "${JQ_ITEMS}"'.[] | "== \(.service)", ((.entries // [])[-$n:][]? | .line)' >&2 2>/dev/null || true
    echo "::endgroup::" >&2
  fi
}

# Refuse to deploy with values compose would silently replace by defaults (names only are printed).
missing=()
for key in ${REQUIRED_DEPLOY_VARS:-TRAEFIK_HOST}; do
  printf '%s\n' "$DEPLOY_ENV" | grep -qE "^${key}=.+" || missing+=("$key")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "Missing or empty deploy values: ${missing[*]}" >&2
  echo "Set them as GitHub variables or secrets in the deploy environment." >&2
  exit 1
fi

# Hostinger rejects compose content over 8192 characters, so full-line comments are not sent.
STRIPPED="$(mktemp)"
trap 'rm -f "$STRIPPED"' EXIT
grep -v '^[[:space:]]*#' "$COMPOSE" >"$STRIPPED" || true
body="$(jq -n --arg project_name "$PROJECT" --rawfile content "$STRIPPED" --arg environment "$DEPLOY_ENV" \
  '{project_name: $project_name, content: $content, environment: $environment}')"

echo "Deploying project '${PROJECT}' to VM ${HOSTINGER_VM_ID} (compose sent as content)"
split_response "$(api POST "/docker" "$body")"
if [ "$RESP_CODE" -lt 200 ] || [ "$RESP_CODE" -ge 300 ]; then
  fail_with_message "Hostinger rejected the deployment request"
  exit 1
fi

action_id="$(printf '%s' "$RESP_BODY" | jq -r '.id // .data.id // empty' 2>/dev/null || true)"
if [ -n "$action_id" ]; then
  echo "Hostinger action ${action_id} started; waiting up to ${ACTION_TIMEOUT}s"
  waited=0
  while :; do
    split_response "$(api GET "/actions/${action_id}")"
    state="$(printf '%s' "$RESP_BODY" | jq -r '.state // .data.state // empty' 2>/dev/null || true)"
    case "$state" in
      success) echo "Action finished: success"; break ;;
      error|cancelled) echo "Action finished: ${state}" >&2; diagnostics; exit 1 ;;
    esac
    if [ "$waited" -ge "$ACTION_TIMEOUT" ]; then
      echo "Timed out waiting for the Hostinger action (last state: ${state:-unknown})" >&2
      diagnostics
      exit 1
    fi
    sleep "$INTERVAL"
    waited=$((waited + INTERVAL))
  done
else
  echo "No action id in the response; checking containers directly"
fi

# The action ending only means the compose project was applied. Wait for the containers to settle.
echo "Waiting up to ${HEALTH_TIMEOUT}s for web to become healthy"
waited=0
while :; do
  split_response "$(api GET "/docker/${PROJECT}/containers")"
  containers="$(printf '%s' "$RESP_BODY" | jq -c "${JQ_ITEMS}"'.' 2>/dev/null || echo '[]')"
  bad="$(printf '%s' "$containers" | jq -r '[.[]? | select(.state=="restarting" or .state=="dead" or (.state=="exited" and (.name | test("migrate") | not)))] | length' 2>/dev/null || echo 0)"
  migrate_failed="$(printf '%s' "$containers" | jq -r '[.[]? | select((.name | test("migrate")) and .state=="exited" and ((.status // "") | test("Exited \\(0\\)") | not))] | length' 2>/dev/null || echo 0)"
  web_ok="$(printf '%s' "$containers" | jq -r '[.[]? | select((.name | test("web")) and .state=="running" and (.health=="healthy" or (.health // "")==""))] | length' 2>/dev/null || echo 0)"
  web_healthy="$(printf '%s' "$containers" | jq -r '[.[]? | select((.name | test("web")) and .health=="healthy")] | length' 2>/dev/null || echo 0)"

  if [ "$bad" != "0" ] || [ "$migrate_failed" != "0" ]; then
    echo "A container is failing:" >&2
    diagnostics
    exit 1
  fi
  if [ "$web_healthy" != "0" ]; then
    echo "web is healthy:"
    print_containers
    exit 0
  fi
  if [ "$waited" -ge "$HEALTH_TIMEOUT" ]; then
    echo "web did not become healthy within ${HEALTH_TIMEOUT}s (running without a healthcheck result: ${web_ok})" >&2
    diagnostics
    exit 1
  fi
  sleep "$INTERVAL"
  waited=$((waited + INTERVAL))
done
