#!/usr/bin/env bash
# Secondary deep check for Open Indiana Law.
# Primary alarm: Better Stack (uptime/README.md). This script proves more than
# an HTTP status code: the public site, readiness (/healthz, or /health until
# that exists), a real MCP initialize, and one cheap statute read.
# A failing run exits non-zero so GitHub can notify. It is not the alarm.
set -uo pipefail

SITE="${OIL_SITE:-https://openindianalaw.org/}"
BASE="${OIL_BASE:-https://mcp.openindianalaw.org}"
SECTION="${OIL_SECTION:-1-1-1-1}"
ATTEMPTS="${OIL_ATTEMPTS:-3}"
RETRY_SLEEP="${OIL_RETRY_SLEEP:-5}"
HTTP_TIMEOUT="${OIL_HTTP_TIMEOUT:-10}"
MCP_TIMEOUT="${OIL_MCP_TIMEOUT:-15}"
PROTOCOL_VERSION="2025-06-18"

if ! command -v jq >/dev/null 2>&1; then
  echo "FAIL: jq is required (it is preinstalled on GitHub-hosted runners)"
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

REQ_CODE="000"
REQ_RC=0
REQ_TIME="0"
REQ_URL=""
LAST_ERROR=""

say() { printf '%s\n' "$*"; }

snippet() {
  local file=$1
  if [[ ! -s "$file" ]]; then
    return 0
  fi
  tr '\n\r' '  ' <"$file" | cut -c1-300
}

request() {
  local method=$1 url=$2 timeout=$3
  shift 3
  : >"$TMP/body"
  : >"$TMP/err"
  : >"$TMP/hdr"
  REQ_URL=$url
  REQ_CODE="000"
  REQ_TIME="0"
  local meta
  if meta=$(curl -sS --connect-timeout 5 --max-time "$timeout" --max-redirs 5 \
    -D "$TMP/hdr" -o "$TMP/body" -w '%{http_code} %{time_total}' \
    -X "$method" "$url" "$@" 2>"$TMP/err"); then
    REQ_RC=0
  else
    REQ_RC=$?
  fi
  REQ_CODE=${meta%% *}
  REQ_TIME=${meta##* }
  if [[ -z "$REQ_CODE" || "$REQ_CODE" == "$REQ_TIME" ]]; then
    REQ_CODE="000"
    REQ_TIME="0"
  fi
}

fail_request() {
  local what=$1
  local err body
  err=$(snippet "$TMP/err")
  body=$(snippet "$TMP/body")
  LAST_ERROR="${what}: HTTP ${REQ_CODE} curl_exit=${REQ_RC} after ${REQ_TIME}s url=${REQ_URL}"
  say "FAIL ${what}"
  say "  url: ${REQ_URL}"
  say "  http_status: ${REQ_CODE}"
  say "  curl_exit: ${REQ_RC}"
  say "  seconds: ${REQ_TIME}"
  if [[ -n "$err" ]]; then
    say "  curl: ${err}"
  fi
  if [[ -n "$body" ]]; then
    say "  body: ${body}"
  fi
  return 1
}

# Streamable HTTP may answer with a JSON body or an SSE "data:" line.
json_body() {
  if grep -q '^data:' "$TMP/body"; then
    grep '^data:' "$TMP/body" | tail -n 1 | sed 's/^data:[[:space:]]*//' >"$TMP/json"
  else
    cp "$TMP/body" "$TMP/json"
  fi
}

check_site() {
  request GET "$SITE" "$HTTP_TIMEOUT" -L
  if [[ "$REQ_RC" -ne 0 || "$REQ_CODE" != "200" ]]; then
    fail_request "site"
    return 1
  fi
  if ! grep -q 'Open Indiana Law' "$TMP/body"; then
    LAST_ERROR="site HTTP 200 but body did not contain 'Open Indiana Law' url=${REQ_URL}"
    say "FAIL site body did not contain 'Open Indiana Law'"
    say "  url: ${REQ_URL}"
    say "  body: $(snippet "$TMP/body")"
    return 1
  fi
  say "site ${REQ_URL} -> HTTP 200 in ${REQ_TIME}s"
}

# /healthz is the readiness endpoint the indiana-code server is adding.
# On 2026-12-14 it still returned 404, so 404/405 fall back to /health.
check_readiness() {
  request GET "${BASE}/healthz" "$HTTP_TIMEOUT" -L
  if [[ "$REQ_RC" -ne 0 && "$REQ_CODE" == "000" ]]; then
    fail_request "readiness ${BASE}/healthz"
    return 1
  fi
  if [[ "$REQ_CODE" == "404" || "$REQ_CODE" == "405" ]]; then
    say "readiness ${BASE}/healthz -> HTTP ${REQ_CODE} (not deployed); falling back to ${BASE}/health"
    request GET "${BASE}/health" "$HTTP_TIMEOUT" -L
    if [[ "$REQ_RC" -ne 0 || "$REQ_CODE" != "200" ]]; then
      fail_request "readiness fallback ${BASE}/health"
      return 1
    fi
    if ! jq -e '.ok == true' "$TMP/body" >/dev/null 2>&1; then
      LAST_ERROR="fallback /health did not return {\"ok\":true} url=${BASE}/health"
      say "FAIL readiness fallback body was not {\"ok\":true}"
      say "  url: ${BASE}/health"
      say "  body: $(snippet "$TMP/body")"
      return 1
    fi
    say "readiness ${BASE}/health -> HTTP 200 ok:true (fallback) in ${REQ_TIME}s"
    return 0
  fi
  if [[ "$REQ_CODE" != "200" ]]; then
    fail_request "readiness ${BASE}/healthz"
    return 1
  fi
  if ! readiness_body_ok; then
    return 1
  fi
  say "readiness ${BASE}/healthz -> HTTP 200 in ${REQ_TIME}s"
}

readiness_body_ok() {
  local trimmed lower
  trimmed=$(tr -d '[:space:]' <"$TMP/body")
  if [[ -z "$trimmed" ]]; then
    return 0
  fi
  if [[ "$trimmed" == \<* ]]; then
    LAST_ERROR="healthz HTTP 200 but body was HTML url=${BASE}/healthz"
    say "FAIL readiness body looks like HTML"
    say "  url: ${BASE}/healthz"
    say "  body: $(snippet "$TMP/body")"
    return 1
  fi
  lower=$(printf '%s' "$trimmed" | tr '[:upper:]' '[:lower:]')
  case "$lower" in
    ok | ready | healthy | up) return 0 ;;
  esac
  if ! jq -e . "$TMP/body" >/dev/null 2>&1; then
    LAST_ERROR="healthz body was not JSON or a plain ok/ready token url=${BASE}/healthz"
    say "FAIL readiness body was not JSON or a plain ok/ready token"
    say "  url: ${BASE}/healthz"
    say "  body: $(snippet "$TMP/body")"
    return 1
  fi
  if ! jq -e '
    . as $d
    | ((($d | has("ok")) | not) or ($d.ok == true))
    and ((($d | has("ready")) | not) or ($d.ready == true))
    and (
      (($d | has("status")) | not)
      or (
        ($d.status | type) == "string"
        and (($d.status | ascii_downcase) | IN("ok", "ready", "healthy", "up", "pass"))
      )
    )
    and (
      ($d.ok == true)
      or ($d.ready == true)
      or (
        (($d | has("status")) and ($d.status | type) == "string")
        and (($d.status | ascii_downcase) | IN("ok", "ready", "healthy", "up", "pass"))
      )
      or ((($d | has("ok")) or ($d | has("ready")) or ($d | has("status"))) | not)
    )
  ' "$TMP/body" >/dev/null; then
    LAST_ERROR="healthz JSON did not report ready url=${BASE}/healthz"
    say "FAIL readiness JSON did not report ready"
    say "  url: ${BASE}/healthz"
    say "  body: $(snippet "$TMP/body")"
    return 1
  fi
}

mcp_headers() {
  MCP_CURL_HEADERS=(
    -H 'content-type: application/json'
    -H 'accept: application/json, text/event-stream'
    -H "mcp-protocol-version: ${PROTOCOL_VERSION}"
  )
  if [[ -n "${MCP_SESSION:-}" ]]; then
    MCP_CURL_HEADERS+=(-H "mcp-session-id: ${MCP_SESSION}")
  fi
}

check_mcp() {
  local init_body session proto name call_body snap
  MCP_SESSION=""
  init_body='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"'"${PROTOCOL_VERSION}"'","capabilities":{},"clientInfo":{"name":"open-indiana-law-status","version":"1"}}}'
  mcp_headers
  request POST "${BASE}/mcp" "$MCP_TIMEOUT" "${MCP_CURL_HEADERS[@]}" --data-binary "$init_body"
  if [[ "$REQ_RC" -ne 0 || "$REQ_CODE" != "200" ]]; then
    fail_request "mcp initialize"
    return 1
  fi
  json_body
  if ! proto=$(jq -er '.result.protocolVersion | strings | select(length > 0)' "$TMP/json" 2>"$TMP/jqerr"); then
    LAST_ERROR="mcp initialize HTTP 200 but no result.protocolVersion url=${BASE}/mcp"
    say "FAIL mcp initialize response had no result.protocolVersion"
    say "  url: ${BASE}/mcp"
    say "  body: $(snippet "$TMP/body")"
    say "  jq: $(snippet "$TMP/jqerr")"
    return 1
  fi
  if ! name=$(jq -er '.result.serverInfo.name | strings | select(length > 0)' "$TMP/json" 2>"$TMP/jqerr"); then
    LAST_ERROR="mcp initialize HTTP 200 but no result.serverInfo.name url=${BASE}/mcp"
    say "FAIL mcp initialize response had no result.serverInfo.name"
    say "  url: ${BASE}/mcp"
    say "  body: $(snippet "$TMP/body")"
    return 1
  fi
  session=$(awk 'BEGIN{IGNORECASE=1} /^mcp-session-id:/ {sub(/\r/, "", $2); print $2; exit}' "$TMP/hdr")
  MCP_SESSION=$session
  PROTOCOL_VERSION=$proto
  say "mcp initialize -> HTTP 200 protocol=${proto} server=${name} session=${session:-none} in ${REQ_TIME}s"

  mcp_headers
  request POST "${BASE}/mcp" "$MCP_TIMEOUT" "${MCP_CURL_HEADERS[@]}" \
    --data-binary '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  if [[ "$REQ_RC" -ne 0 || ( "$REQ_CODE" != "200" && "$REQ_CODE" != "202" && "$REQ_CODE" != "204" ) ]]; then
    fail_request "mcp notifications/initialized"
    return 1
  fi
  say "mcp notifications/initialized -> HTTP ${REQ_CODE} in ${REQ_TIME}s"

  call_body=$(jq -nc --arg id "$SECTION" \
    '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:"ic_get_section",arguments:{section_id:$id}}}')
  mcp_headers
  request POST "${BASE}/mcp" "$MCP_TIMEOUT" "${MCP_CURL_HEADERS[@]}" --data-binary "$call_body"
  if [[ "$REQ_RC" -ne 0 || "$REQ_CODE" != "200" ]]; then
    fail_request "mcp tools/call ic_get_section ${SECTION}"
    return 1
  fi
  json_body
  if ! jq -e --arg id "$SECTION" '
    .error == null
    and (.result.isError != true)
    and (
      (
        .result.structuredContent.found == true
        and .result.structuredContent.section_id == $id
      )
      or (
        [(.result.content // [])[] | (.text // empty) | (fromjson? // empty)]
        | any(.found == true and .section_id == $id)
      )
    )
  ' "$TMP/json" >/dev/null 2>"$TMP/jqerr"; then
    LAST_ERROR="mcp tools/call ic_get_section ${SECTION} did not return found:true url=${BASE}/mcp"
    say "FAIL mcp tools/call ic_get_section ${SECTION} did not return found:true"
    say "  url: ${BASE}/mcp"
    say "  body: $(snippet "$TMP/body")"
    if [[ -s "$TMP/jqerr" ]]; then
      say "  jq: $(snippet "$TMP/jqerr")"
    fi
    return 1
  fi
  snap=$(jq -r '.result.structuredContent.snapshot_id // empty' "$TMP/json")
  say "mcp tools/call ic_get_section ${SECTION} -> found snapshot=${snap:-n/a} in ${REQ_TIME}s"
}

check_once() {
  check_site && check_readiness && check_mcp
}

attempt=1
while [[ "$attempt" -le "$ATTEMPTS" ]]; do
  say "attempt ${attempt}/${ATTEMPTS} at $(date -u +%FT%TZ) site=${SITE} mcp=${BASE}"
  if check_once; then
    say "OK (attempt ${attempt}) at $(date -u +%FT%TZ)"
    exit 0
  fi
  say "attempt ${attempt} failed: ${LAST_ERROR}"
  if [[ "$attempt" -lt "$ATTEMPTS" ]]; then
    say "waiting ${RETRY_SLEEP}s"
    sleep "$RETRY_SLEEP"
  fi
  attempt=$((attempt + 1))
done

say "ALARM: Open Indiana Law deep check failed ${ATTEMPTS} times at $(date -u +%FT%TZ)"
say "  last error: ${LAST_ERROR}"
say "  site: ${SITE}"
say "  mcp: ${BASE}"
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  echo "::error::Open Indiana Law deep check failed: ${LAST_ERROR}"
fi
exit 1
