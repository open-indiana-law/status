#!/usr/bin/env bash
# Local cases for scripts/check.sh. No network. A non-zero exit fails the case.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CHECK="$ROOT/scripts/check.sh"
TMP=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf "$TMP"' EXIT

cat >"$TMP/mock.py" <<'PY'
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODE = os.environ["MODE"]
PORT = int(os.environ["PORT"])


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        return

    def _send(self, code, body, content_type="application/json", extra=None):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("content-type", content_type)
        self.send_header("content-length", str(len(data)))
        if extra:
            for key, value in extra.items():
                self.send_header(key, value)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            if MODE == "site_down":
                self._send(500, "nope", "text/plain")
                return
            self._send(200, "<!doctype html><title>Open Indiana Law</title>", "text/html")
            return
        if path == "/healthz":
            if MODE in ("healthz_missing", "health_bad"):
                self._send(404, "Not Found", "text/plain")
            elif MODE == "healthz_down":
                self._send(503, '{"ok":false,"ready":false}')
            elif MODE == "healthz_html":
                self._send(200, "<html>bad</html>", "text/html")
            elif MODE == "healthz_ready":
                self._send(200, '{"ready":true}')
            elif MODE == "healthz_plain":
                self._send(200, "ok\n", "text/plain")
            else:
                self._send(200, '{"ok":true,"ready":true}')
            return
        if path == "/health":
            if MODE == "health_bad":
                self._send(200, '{"ok":false}')
            else:
                self._send(200, '{"ok":true,"service":"indiana-code","unofficial":true}')
            return
        self._send(404, "Not Found", "text/plain")

    def do_POST(self):
        length = int(self.headers.get("content-length") or 0)
        msg = json.loads(self.rfile.read(length) or b"{}")
        method = msg.get("method")
        extra = {"mcp-session-id": "sess-test"} if MODE == "session" and method == "initialize" else None
        if MODE == "session" and method != "initialize":
            if self.headers.get("mcp-session-id") != "sess-test":
                self._send(400, json.dumps({"jsonrpc": "2.0", "id": msg.get("id"), "error": {"code": -32000, "message": "missing session"}}))
                return
            if not self.headers.get("mcp-protocol-version"):
                self._send(400, json.dumps({"jsonrpc": "2.0", "id": msg.get("id"), "error": {"code": -32000, "message": "missing protocol"}}))
                return
        if method == "initialize":
            if MODE == "init_fail":
                self._send(500, "boom", "text/plain")
                return
            body = {
                "jsonrpc": "2.0",
                "id": msg.get("id"),
                "result": {
                    "protocolVersion": "2025-06-18",
                    "capabilities": {},
                    "serverInfo": {"name": "indiana-code", "version": "test"},
                },
            }
            payload = json.dumps(body)
            if MODE == "sse":
                raw = f"event: message\ndata: {payload}\n\n"
                self._send(200, raw, "text/event-stream", extra)
                return
            self._send(200, payload, "application/json", extra)
            return
        if method == "notifications/initialized":
            self._send(202, "")
            return
        if method == "tools/call":
            if MODE == "tool_fail":
                self._send(200, json.dumps({
                    "jsonrpc": "2.0",
                    "id": msg.get("id"),
                    "result": {"isError": True, "content": [{"type": "text", "text": "nope"}]},
                }))
                return
            section = msg["params"]["arguments"]["section_id"]
            found = {"section_id": section, "found": True, "snapshot_id": "2026"}
            self._send(200, json.dumps({
                "jsonrpc": "2.0",
                "id": msg.get("id"),
                "result": {
                    "isError": False,
                    "structuredContent": found,
                    "content": [{"type": "text", "text": json.dumps(found)}],
                },
            }))
            return
        self._send(400, '{"jsonrpc":"2.0","error":{"code":-32601,"message":"unexpected"}}')


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
PY

pass=0
fail=0
PORT=18765

run_case() {
  local name=$1 mode=$2 want=$3
  shift 3
  local log="$TMP/${name}.log"
  MODE=$mode PORT=$PORT python3 "$TMP/mock.py" &
  local pid=$!
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if curl -sf -m 1 "http://127.0.0.1:${PORT}/" >/dev/null 2>&1 || [[ "$mode" == "site_down" ]]; then
      # site_down still serves GET / with 500, so curl -f fails. Probe the port with --retry-less.
      if curl -s -m 1 -o /dev/null -w '%{http_code}' "http://127.0.0.1:${PORT}/" | grep -q '^[0-9]'; then
        break
      fi
    fi
    sleep 0.05
  done
  set +e
  OIL_SITE="http://127.0.0.1:${PORT}/" \
    OIL_BASE="http://127.0.0.1:${PORT}" \
    OIL_ATTEMPTS=1 \
    OIL_RETRY_SLEEP=0 \
    OIL_HTTP_TIMEOUT=3 \
    OIL_MCP_TIMEOUT=3 \
    "$CHECK" >"$log" 2>&1
  local rc=$?
  set -e
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  local ok=1
  if [[ "$rc" -ne "$want" ]]; then
    ok=0
  fi
  local needle
  for needle in "$@"; do
    if ! grep -q "$needle" "$log"; then
      ok=0
    fi
  done
  if [[ "$ok" -eq 1 ]]; then
    echo "PASS ${name}"
    pass=$((pass + 1))
  else
    echo "FAIL ${name} (exit ${rc}, wanted ${want})"
    cat "$log"
    fail=$((fail + 1))
  fi
  PORT=$((PORT + 1))
}

run_case fallback healthz_missing 0 "falling back" "ok:true" "found snapshot=2026"
run_case healthz_ok healthz_ready 0 "HTTP 200" "found snapshot="
run_case healthz_plain healthz_plain 0 "mcp initialize"
run_case session session 0 "session=sess-test" "found snapshot="
run_case sse sse 0 "protocol=2025-06-18" "server=indiana-code"
run_case healthz_503 healthz_down 1 "http_status: 503"
run_case healthz_html healthz_html 1 "HTML"
run_case health_false health_bad 1 "ok"
run_case site_down site_down 1 "FAIL site"
run_case init_fail init_fail 1 "mcp initialize"
run_case tool_error tool_fail 1 "found:true"

# Closed port: transport error must include the curl exit, not a bare "request failed".
log="$TMP/closed.log"
set +e
OIL_SITE="http://127.0.0.1:1/" \
  OIL_BASE="http://127.0.0.1:1" \
  OIL_ATTEMPTS=1 \
  OIL_RETRY_SLEEP=0 \
  OIL_HTTP_TIMEOUT=2 \
  OIL_MCP_TIMEOUT=2 \
  "$CHECK" >"$log" 2>&1
rc=$?
set -e
if [[ "$rc" -ne 0 ]] && grep -q "curl_exit=" "$log"; then
  echo "PASS transport_error"
  pass=$((pass + 1))
else
  echo "FAIL transport_error (exit ${rc})"
  cat "$log"
  fail=$((fail + 1))
fi

echo "${pass} passed, ${fail} failed"
[[ "$fail" -eq 0 ]]
