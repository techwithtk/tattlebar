#!/bin/bash
# End-to-end check with real requests. No mocks.
#
#   1. builds `tattle`
#   2. starts the proxy on a random port, with its data in a temp folder
#   3. sends real requests with `curl -x` and reads back what was recorded
#   4. blocks a host and checks the proxy refuses it
#
# Needs: network access, curl, lsof, and python3 (ships with the Command Line Tools) to read JSON.
# Touches nothing outside the temp folder. Exit code 0 means every check passed.

set -u
cd "$(dirname "$0")/.."

ALLOWED_HOST="${TATTLE_TEST_ALLOWED_HOST:-example.com}"
BLOCKED_HOST="${TATTLE_TEST_BLOCKED_HOST:-example.org}"

pass=0
fail=0
ok()   { pass=$((pass + 1)); printf '  PASS  %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"; }
check() { # check "name" "actual" "expected"
  if [ "$2" = "$3" ]; then ok "$1 ($2)"; else bad "$1: expected $3, got $2"; fi
}

echo "==> build"
swift build --product tattle 2>&1 | grep -v "search path" | tail -1
BIN="$(swift build --show-bin-path 2>/dev/null)/tattle"
[ -x "$BIN" ] || { echo "tattle binary not found at $BIN"; exit 2; }

export TATTLE_HOME="$(mktemp -d "${TMPDIR:-/tmp}/tattle-itest.XXXXXX")"
"$BIN" serve --port 0 >"$TATTLE_HOME/serve.log" 2>&1 &
SERVE_PID=$!
cleanup() { kill -INT "$SERVE_PID" 2>/dev/null; wait "$SERVE_PID" 2>/dev/null; rm -rf "$TATTLE_HOME"; }
trap cleanup EXIT

for _ in $(seq 1 50); do [ -s "$TATTLE_HOME/runtime.json" ] && break; sleep 0.1; done
[ -s "$TATTLE_HOME/runtime.json" ] || { echo "proxy did not start"; cat "$TATTLE_HOME/serve.log"; exit 2; }

json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
PORT="$(json 'd["port"]' <"$TATTLE_HOME/runtime.json")"
TOKEN="$(json 'd["token"]' <"$TATTLE_HOME/runtime.json")"
echo "==> proxy on 127.0.0.1:$PORT (pid $SERVE_PID), data in $TATTLE_HOME"

# Reads one value for one agent out of the recorded summary.
# usage: recorded AGENT 'python expression over a (the agent) and h (its first host)'
recorded() {
  curl -sS --noproxy '*' -H "X-Tattle-Token: $TOKEN" \
    "http://127.0.0.1:$PORT/__tattle/summary?scope=all&agent=$1" |
    python3 -c "
import json,sys
d=json.load(sys.stdin)
agents=[a for a in d['agents'] if a['agent']=='$1']
if not agents: print('no-such-agent'); sys.exit()
a=agents[0]; h=a['hosts'][0] if a['hosts'] else {}
print($2)"
}

echo "==> 1. listens on loopback only"
LISTEN="$(lsof -nP -a -p "$SERVE_PID" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $9}' | sort -u | tr '\n' ' ')"
echo "      listening sockets: $LISTEN"
case "$LISTEN" in
  *'*:'*|*'0.0.0.0'*|*'[::]'*) bad "a socket is not bound to loopback" ;;
  *127.0.0.1:*) ok "every listening socket is 127.0.0.1" ;;
  *) bad "no listening socket found" ;;
esac

echo "==> 2. allowed host over a CONNECT tunnel (https://$ALLOWED_HOST)"
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -x "http://itest:run1@127.0.0.1:$PORT" "https://$ALLOWED_HOST/")"
check "curl got an answer from the origin" "$CODE" "200"
sleep 0.4
check "recorded host" "$(recorded itest 'h.get("host")')" "$ALLOWED_HOST"
check "recorded label" "$(recorded itest 'a["agent"]')" "itest"
check "recorded session" "$(recorded itest 'a["session"]')" "run1"
check "bytes sent are above zero" "$(recorded itest 'h.get("bytesUp",0) > 0')" "True"
check "bytes received are above zero" "$(recorded itest 'h.get("bytesDown",0) > 0')" "True"
echo "      recorded: $(recorded itest '"%s up %d B, down %d B, %d connection(s)" % (h["host"], h["bytesUp"], h["bytesDown"], h["connections"])')"

echo "==> 3. plain HTTP through the proxy (http://$ALLOWED_HOST)"
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -x "http://plain:run1@127.0.0.1:$PORT" "http://$ALLOWED_HOST/")"
check "curl got an answer from the origin" "$CODE" "200"
sleep 0.4
check "recorded host" "$(recorded plain 'h.get("host")')" "$ALLOWED_HOST"
check "recorded port" "$(recorded plain 'h.get("ports")')" "[80]"
check "bytes both ways are above zero" "$(recorded plain 'h.get("bytesUp",0) > 0 and h.get("bytesDown",0) > 0')" "True"

echo "==> 4. tattle run gives a command its own port (no label in the request)"
"$BIN" run --quiet --label wrapped curl -sS -o /dev/null "https://$ALLOWED_HOST/"
check "wrapped command exit code" "$?" "0"
sleep 0.4
check "recorded label" "$(recorded wrapped 'a["agent"]')" "wrapped"
check "recorded host" "$(recorded wrapped 'h.get("host")')" "$ALLOWED_HOST"
check "bytes sent are above zero" "$(recorded wrapped 'h.get("bytesUp",0) > 0')" "True"

echo "==> 5. blocked host is refused (https://$BLOCKED_HOST)"
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -x "http://blk:run1@127.0.0.1:$PORT" "https://$BLOCKED_HOST/")"
check "before blocking, the host answers" "$CODE" "200"
"$BIN" block "$BLOCKED_HOST" >/dev/null
check "tattle block exit code" "$?" "0"
CONNECT_CODE="$(curl -sS -o /dev/null -w '%{http_connect}' -x "http://blk:run2@127.0.0.1:$PORT" "https://$BLOCKED_HOST/" 2>"$TATTLE_HOME/curl-blocked.err")"
CURL_EXIT=$?
echo "      curl said: $(tr -d '\n' <"$TATTLE_HOME/curl-blocked.err")"
check "proxy answered the CONNECT with" "$CONNECT_CODE" "403"
check "curl failed (exit code is not 0)" "$([ "$CURL_EXIT" -ne 0 ] && echo yes || echo no)" "yes"
sleep 0.4
check "the refusal was recorded" "$(recorded blk 'h.get("blockedAttempts")')" "1"
check "the host is marked blocked" "$(recorded blk 'h.get("blocked")')" "True"
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -x "http://blk:run2@127.0.0.1:$PORT" "https://$ALLOWED_HOST/")"
check "other hosts still work while one is blocked" "$CODE" "200"

echo "==> 6. unblock restores it"
"$BIN" unblock "$BLOCKED_HOST" >/dev/null
CODE="$(curl -sS -o /dev/null -w '%{http_code}' -x "http://blk:run3@127.0.0.1:$PORT" "https://$BLOCKED_HOST/")"
check "after unblocking, the host answers" "$CODE" "200"

echo "==> 7. the control API needs the token"
CODE="$(curl -sS --noproxy '*' -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/__tattle/summary")"
check "summary without a token" "$CODE" "401"
CODE="$(curl -sS --noproxy '*' -o /dev/null -w '%{http_code}' -H "X-Tattle-Token: $TOKEN" -H "Host: evil.example" "http://127.0.0.1:$PORT/__tattle/summary")"
check "summary with a foreign Host header" "$CODE" "403"

echo "==> 8. finished connections are on disk"
LINES="$(wc -l <"$TATTLE_HOME/connections.jsonl" | tr -d ' ')"
check "connections.jsonl has one line per finished connection" "$([ "$LINES" -ge 6 ] && echo yes || echo "no ($LINES)")" "yes"
echo "      $LINES lines; first line:"
head -1 "$TATTLE_HOME/connections.jsonl" | cut -c1-230 | sed 's/^/      /'

echo
echo "==> $pass passed, $fail failed"
[ "$fail" -eq 0 ]
