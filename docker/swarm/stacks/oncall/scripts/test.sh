#!/bin/sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"

cat >"$work/bin/curl" <<'EOF'
#!/bin/sh
out=""
url=""
data=""
config=""
while [ $# -gt 0 ]; do
  case "$1" in
    -K) config=$2; shift 2 ;;
    -o) out=$2; shift 2 ;;
    -d) data=$2; shift 2 ;;
    -H) printf 'H %s\n' "$2" >> "$FAKE_LOG"; shift 2 ;;
    --retry) printf 'RETRY %s\n' "$2" >> "$FAKE_LOG"; shift 2 ;;
    -w | -X | --max-time) shift 2 ;;
    http*) url=$1; printf 'URLARG %s\n' "$1" >> "$FAKE_LOG"; shift ;;
    *) shift ;;
  esac
done
if [ "$config" = - ]; then url=$(sed -n 's/^url = "\(.*\)"$/\1/p'); fi
case "$url" in
  "$FAKE_CHAT_URL")
    kind=CHAT
    code=${FAKE_CHAT_CODE:-200}
    case "$data" in *cardsV2*) code=${FAKE_CARD_CODE:-$code} ;; esac
    ;;
  *) kind=API; code=${FAKE_CODE:-204} ;;
esac
printf '%s %s\n' "$kind" "$url" >> "$FAKE_LOG"
printf '%s %s\n' "${kind}DATA" "$data" >> "$FAKE_LOG"
if [ -n "$out" ]; then printf '%s' "${FAKE_BODY:-}" > "$out"; fi
printf '%s' "$code"
if [ "$code" = 000 ]; then exit 7; fi
EOF
chmod +x "$work/bin/curl"

for dir in secrets nosecret secret-nonl secret-empty secret-alt; do
  mkdir -p "$work/$dir"
done
printf 'http://chat.test/hook\n' >"$work/secrets/chat_webhook"
printf 'http://chat.test/hook' >"$work/secret-nonl/chat_webhook"
: >"$work/secret-empty/chat_webhook"
printf 'http://chat.test/hook-secret\n' >"$work/secret-alt/chat_webhook"

WED_0100=1790730000
WED_0559=1790747940
WED_0600=1790748000
TUE_2359=1790726340
SAT_0000=1790985600
SAT_0130=1790991000
THU_0605=1790834700
THU_0130=1790818200
WED_0905=1790759100

RUNS_URL=https://github.com/freeCodeCamp/news/actions/workflows/deploy-eng.yml

failures=0
log="$work/log"
status=0

run_dispatch() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" \
    FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
    GITHUB_DISPATCH_TOKEN=tok DISPATCH_REPO=freeCodeCamp/news \
    DISPATCH_WORKFLOW=deploy-eng.yml GITHUB_API_URL="http://api.test" \
    CHAT_SECRET_DIR="$work/secrets" \
    "$@" sh "$here/dispatch.sh" >"$work/out" 2>&1
  status=$?
}

check() {
  if [ "$2" = "$3" ]; then
    printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s: want [%s] got [%s]\n' "$1" "$3" "$2"
    sed 's/^/     | /' "$work/out" "$log"
    failures=$((failures + 1))
  fi
}

api_calls() { grep -c '^API ' "$log"; }
dispatch_calls() { grep -c '^API .*/dispatches$' "$log"; }
chat_calls() { grep -c '^CHAT ' "$log"; }

card_probe='import json, sys
mode, args = sys.argv[1], sys.argv[2:]
m = json.loads(sys.stdin.readline())
c = m["cardsV2"][0]["card"]
widgets = c["sections"][0]["widgets"]
body = [w["textParagraph"]["text"] for w in widgets if "textParagraph" in w]
buttons = ["[%s](%s)" % (b["text"], b["onClick"]["openLink"]["url"])
           for w in widgets if "buttonList" in w for b in w["buttonList"]["buttons"]]
view = "\n".join([m["fallbackText"], c["header"]["title"], c["header"]["subtitle"]] + body + buttons)
if mode == "has":
    print(int(all(a in view for a in args)))
elif mode == "is":
    print(int(m["fallbackText"] == args[0]))
elif mode == "lines":
    print(len(body[0].split("<br>")) if "\n" not in m["fallbackText"] else -1)
elif mode == "field":
    print({"title": c["header"]["title"], "subtitle": c["header"]["subtitle"],
           "body": body[0], "buttons": " ".join(buttons)}[args[0]])'

chat_card() {
  grep '^CHATDATA ' "$log" | sed 's/^CHATDATA //' | python3 -c "$card_probe" "$@" 2>&1
}

chat_text_has() { chat_card has "$@"; }
chat_lines() { chat_card lines; }

second_post_probe='import json, sys
print(json.loads(sys.stdin.read())["text"])'

chat_second_text() {
  grep '^CHATDATA ' "$log" | sed -n '2s/^CHATDATA //p' | python3 -c "$second_post_probe" 2>&1
}

LAST_OK='{"workflow_runs":[{"id":1,"status":"completed","conclusion":"success","html_url":"https://github.com/freeCodeCamp/news/actions/runs/1"}]}'
LAST_FAILED='{"workflow_runs":[{"id":2,"status":"completed","conclusion":"failure","html_url":"https://github.com/freeCodeCamp/news/actions/runs/2"}]}'

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0100 FAKE_CODE=200 FAKE_BODY="$LAST_OK"
check "avoid inside window exits 0" "$status" 0
check "avoid inside window starts nothing" "$(dispatch_calls)" 0
check "avoid inside window reads the last main run" "$(grep '^API ' "$log")" \
  "API http://api.test/repos/freeCodeCamp/news/actions/workflows/deploy-eng.yml/runs?branch=main&status=completed&per_page=1"
check "avoid skip after a good run posts no chat" "$(chat_calls)" 0

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0100 FAKE_CODE=200 FAKE_BODY="$LAST_FAILED"
check "avoid skip after a failed run exits 0" "$status" 0
check "avoid skip after a failed run starts nothing" "$(dispatch_calls)" 0
check "avoid skip after a failed run is a standard warn line" \
  "$(chat_text_has '⚠️ dispatch · freeCodeCamp/news deploy-eng.yml · skipped: inside the maintenance window, the last run is failure')" 1
check "avoid skip after a failed run links that run" \
  "$(chat_text_has '[last run](https://github.com/freeCodeCamp/news/actions/runs/2)')" 1
check "avoid skip warn is one line" "$(chat_lines)" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$((WED_0100 + 2 * 3600 + 5 * 60)) FAKE_CODE=200 FAKE_BODY="$LAST_FAILED"
check "second window skip after a failed run posts no chat" "$(chat_calls)" 0

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0100 DISPATCH_REF=refs/heads/main FAKE_CODE=200 FAKE_BODY="$LAST_FAILED"
check "full ref reads runs by branch name" "$(grep -c '^API .*runs?branch=main&' "$log")" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0100 FAKE_CODE=200 \
  FAKE_BODY='{"workflow_runs":[{"conclusion":"cancelled","html_url":"https://x.test/3"}]}'
check "avoid skip after a cancelled run posts chat" "$(chat_text_has 'the last run is cancelled')" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0100 FAKE_CODE=503 FAKE_BODY=down
check "avoid skip with an unreadable API exits 0" "$status" 0
check "avoid skip with an unreadable API posts no chat" "$(chat_calls)" 0

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0559
check "window includes Wed 05:59" "$(dispatch_calls)" 0

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$SAT_0000
check "window includes Sat 00:00" "$(dispatch_calls)" 0

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0600
check "window excludes Wed 06:00" "$(dispatch_calls)" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$TUE_2359
check "window excludes Tue 23:59" "$(dispatch_calls)" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$WED_0905
check "window excludes Wed 09:05 (leading-zero hour)" "$(dispatch_calls)" 1

run_dispatch WINDOW_POLICY=avoid DISPATCH_NOW=$THU_0605
check "avoid outside window exits 0" "$status" 0
check "avoid outside window dispatches once" "$(api_calls)" 1
check "dispatch URL" "$(grep '^API ' "$log")" \
  "API http://api.test/repos/freeCodeCamp/news/actions/workflows/deploy-eng.yml/dispatches"
check "dispatch body" "$(grep '^APIDATA ' "$log")" 'APIDATA {"ref":"main"}'
check "bearer header" "$(grep -c '^H Authorization: Bearer tok$' "$log")" 1
check "api version header" "$(grep -c '^H X-GitHub-Api-Version: 2022-11-28$' "$log")" 1
check "success posts no chat" "$(chat_calls)" 0
check "dispatch POST is never retried" "$(grep -c '^RETRY ' "$log")" 0

run_dispatch WINDOW_POLICY=require DISPATCH_NOW=$SAT_0130
check "require inside window dispatches" "$(api_calls)" 1
check "require inside window exits 0" "$status" 0

run_dispatch WINDOW_POLICY=require DISPATCH_NOW=$THU_0130
check "require outside window exits 1" "$status" 1
check "require outside window makes no API call" "$(api_calls)" 0
check "require outside window posts chat" "$(chat_calls)" 1
check "refusal names the target" "$(grep -c 'freeCodeCamp/news deploy-eng.yml' "$log")" 1
check "refusal is a standard warn line" \
  "$(chat_text_has '⚠️ dispatch · freeCodeCamp/news deploy-eng.yml · refused: outside')" 1
check "refusal is one line" "$(chat_lines)" 1

run_dispatch DISPATCH_NOW=$WED_0100
check "no policy dispatches inside window" "$(api_calls)" 1

run_dispatch DISPATCH_NOW=$THU_0605 DISPATCH_REF=release
check "ref override" "$(grep '^APIDATA ' "$log")" 'APIDATA {"ref":"release"}'

run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=401 FAKE_BODY='{"message":"Bad credentials"}'
check "API 401 exits 1" "$status" 1
check "API 401 posts chat" "$(chat_calls)" 1
check "chat is JSON with status and API message" "$(chat_text_has 'HTTP 401' 'Bad credentials')" 1
check "API failure is a standard fail line" \
  "$(chat_text_has '🔴 dispatch · freeCodeCamp/news deploy-eng.yml · failed: HTTP 401')" 1
check "API failure links the workflow runs" \
  "$(chat_text_has "[runs]($RUNS_URL)")" 1
check "API failure is one line" "$(chat_lines)" 1

run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=000
check "transport failure exits 1" "$status" 1
check "transport failure posts chat" "$(chat_calls)" 1
check "transport failure reports HTTP 000" "$(chat_text_has 'HTTP 000')" 1

tab=$(printf '\t')
cr=$(printf '\r')
run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=500 \
  FAKE_BODY="bad${tab}gate${cr} \"quoted\" back\\slash é and ✓"
check "control characters still give valid JSON" "$(chat_text_has '"quoted"' 'back\slash')" 1

run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=502 FAKE_BODY="$(printf 'bad\ngateway\n<html>')"
check "multi-line API body still gives one line" "$(chat_lines)" 1
check "angle brackets are escaped in the card text" "$(chat_text_has 'bad gateway &lt;html&gt;')" 1

run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=401 CHAT_SECRET_DIR="$work/nosecret"
check "empty webhook still exits 1" "$status" 1
check "empty webhook posts no chat" "$(chat_calls)" 0

run_dispatch DISPATCH_NOW=$THU_0605 FAKE_CODE=401 CHAT_SECRET_DIR="$work/secret-empty"
check "empty webhook secret still exits 1" "$status" 1
check "empty webhook secret is logged" \
  "$(grep -c "^chat: no webhook in $work/secret-empty/chat_webhook, message not sent$" "$work/out")" 1

run_dispatch DISPATCH_NOW=$THU_0605 GITHUB_DISPATCH_TOKEN= CHAT_SECRET_DIR="$work/secret-empty"
check "missing token with an empty webhook secret still exits 2" "$status" 2

run_dispatch DISPATCH_NOW=$THU_0605 GITHUB_DISPATCH_TOKEN=
check "missing token exits 2" "$status" 2
check "missing token makes no API call" "$(api_calls)" 0
check "missing token posts chat" "$(chat_calls)" 1
check "config chat names the variable" "$(chat_text_has GITHUB_DISPATCH_TOKEN)" 1
check "config error is a standard fail line" \
  "$(chat_text_has '🔴 dispatch · freeCodeCamp/news deploy-eng.yml · misconfigured: ')" 1
check "config error is one line" "$(chat_lines)" 1

run_dispatch DISPATCH_NOW=$THU_0605 WINDOW_POLICY=sometimes
check "bad policy exits 2" "$status" 2
check "bad policy makes no API call" "$(api_calls)" 0
check "bad policy posts chat" "$(chat_calls)" 1

BUILT="Thu, 01 Oct 2026 13:24:00 +0000"
BUILT_AT=1790861040
FRI_BUILT="Fri, 02 Oct 2026 21:30:00 +0000"
SAT_0759=1791014340
SAT_0800=1791014400
WED_0759=1790755140
HOUR=3600

feed_xml() {
  printf '<rss>\n  <channel>\n    <ttl>60</ttl>\n'
  printf '    <lastBuildDate>%s</lastBuildDate>\n  </channel>\n</rss>\n' "$1"
}

run_watchdog() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" \
    FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" FAKE_CODE=200 \
    FAKE_BODY="$(feed_xml "$BUILT")" \
    CHAT_SECRET_DIR="$work/secrets" \
    "$@" sh "$here/watchdog.sh" >"$work/out" 2>&1
  status=$?
}

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR - 60))
check "fresh feed exits 0" "$status" 0
check "fresh feed posts no chat" "$(chat_calls)" 0
check "default feed URL" "$(grep '^API ' "$log")" "API https://www.freecodecamp.org/news/rss.xml"
check "feed GET is retried" "$(grep -c '^RETRY 2$' "$log")" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR))
check "age equal to the limit is fresh" "$(chat_calls)" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT - 30 * 60))
check "build under 1h in the future is fresh" "$status" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT - 2 * HOUR))
check "build over 1h in the future exits 1" "$status" 1
check "build over 1h in the future posts chat" "$(chat_text_has 'in the future')" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR + 30 * 60))
check "first stale tick exits 1" "$status" 1
check "first stale tick posts chat" "$(chat_calls)" 1
check "stale chat names build, age and limit" \
  "$(chat_text_has "$BUILT" '5h 30m' 'limit 5h')" 1
check "stale chat links the deploy runs" \
  "$(chat_text_has "[runs]($RUNS_URL)")" 1
check "stale chat is a standard fail line" \
  "$(chat_text_has '🔴 watchdog · news English · stale: last build ')" 1
check "stale chat is one line" "$(chat_lines)" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 6 * HOUR + 2))
check "first stale tick that starts late posts chat" "$(chat_calls)" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 6 * HOUR + 30 * 60))
check "second stale tick exits 1" "$status" 1
check "second stale tick posts no chat" "$(chat_calls)" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 10 * HOUR + 30 * 60))
check "stale tick before the reminder posts no chat" "$(chat_calls)" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 11 * HOUR + 30 * 60))
check "reminder tick posts chat" "$(chat_calls)" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR - 60)) \
  FAKE_BODY="$(feed_xml 'Thu, 01 Oct 2026 18:54:00 +0530')"
check "positive offset is applied" "$(chat_calls)" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR + 60)) \
  FAKE_BODY="$(feed_xml 'Thu, 01 Oct 2026 09:24:00 -0400')"
check "negative offset is applied" "$(chat_calls)" 1

run_watchdog WATCHDOG_NOW=$SAT_0759 FAKE_BODY="$(feed_xml "$FRI_BUILT")"
check "quiet hours exit 0" "$status" 0
check "quiet hours fetch nothing" "$(api_calls)" 0

run_watchdog WATCHDOG_NOW=$WED_0759 FAKE_BODY="$(feed_xml "$FRI_BUILT")"
check "quiet hours include Wed 07:59" "$(api_calls)" 0

run_watchdog WATCHDOG_NOW=$SAT_0800 FAKE_BODY="$(feed_xml "$FRI_BUILT")"
check "first tick after quiet hours posts chat" "$(chat_calls)" 1

run_watchdog WATCHDOG_NOW=$((SAT_0800 + 2 * HOUR)) FAKE_BODY="$(feed_xml "$FRI_BUILT")"
check "later tick after quiet hours follows the reminder" "$(chat_calls)" 0

run_watchdog WATCHDOG_NOW=$((BUILT_AT + HOUR)) FAKE_CODE=503
check "feed 503 exits 1" "$status" 1
check "feed 503 posts chat" "$(chat_text_has 'feed unreadable' 'HTTP 503')" 1
check "feed error is a standard fail line" \
  "$(chat_text_has '🔴 watchdog · news English · feed unreadable: HTTP 503')" 1
check "feed error links the feed" \
  "$(chat_text_has '[feed](https://www.freecodecamp.org/news/rss.xml)')" 1
check "feed error is one line" "$(chat_lines)" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + HOUR)) FAKE_CODE=000
check "feed transport failure posts chat" "$(chat_text_has 'HTTP 000')" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + HOUR)) FAKE_BODY='<rss></rss>'
check "missing lastBuildDate exits 1" "$status" 1
check "missing lastBuildDate posts chat" "$(chat_text_has 'lastBuildDate')" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + HOUR)) FAKE_BODY="$(feed_xml 'yesterday')"
check "unparseable lastBuildDate posts chat" "$(chat_text_has 'yesterday')" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + HOUR)) \
  FAKE_BODY="$(feed_xml 'Thu, 01 Foo 2026 13:24:51 +0000')"
check "unknown month posts chat" "$(chat_calls)" 1

run_watchdog WATCHDOG_NOW=$((BUILT_AT + 5 * HOUR + 30 * 60)) CHAT_SECRET_DIR="$work/nosecret"
check "stale with empty webhook exits 1" "$status" 1
check "stale with empty webhook posts no chat" "$(chat_calls)" 0

mkdir -p "$work/nocurl"
for tool in sh dirname awk sed tr; do
  ln -s "$(command -v "$tool")" "$work/nocurl/$tool"
done
cat >"$work/nocurl/wget" <<'EOF'
#!/bin/sh
url=""
data=""
while [ $# -gt 0 ]; do
  case "$1" in
    --post-data) data=$2; shift 2 ;;
    --header) printf 'H %s\n' "$2" >> "$FAKE_LOG"; shift 2 ;;
    -O | -T) shift 2 ;;
    http*) url=$1; shift ;;
    *) shift ;;
  esac
done
printf 'CHAT %s\n' "$url" >> "$FAKE_LOG"
printf 'CHATDATA %s\n' "$data" >> "$FAKE_LOG"
case "$data" in *cardsV2*) fail=${FAKE_WGET_CARD_FAIL:-${FAKE_WGET_FAIL:-}} ;; *) fail=${FAKE_WGET_FAIL:-} ;; esac
if [ -n "$fail" ]; then
  printf 'wget: %s: server returned error\n' "$url" >&2
  exit 1
fi
EOF
chmod +x "$work/nocurl/wget"

chat_text_is() { chat_card is "$1"; }

run_relay() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" \
    FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
    CHAT_SECRET_DIR="$work/secrets" \
    "$@" sh "$here/relay.sh" >"$work/out" 2>&1
  status=$?
}

UPDATED=$(printf '1 service(s) updated: prd-news_svc-eng\n\n\n\n')
FAILED=$(printf 'No services updated.\n\n1 service(s) update failed: prd-news_svc-eng\n%s\n' \
  '1 service(s) rollback failed: prd-news_svc-eng')

run_relay RELAY_TYPE=success RELAY_TRIGGER=webhook RELAY_BODY="$UPDATED" \
  RELAY_TITLE='[gantry] 1 service(s) updated, no failures or errors'
check "relay exits 0" "$status" 0
check "relay posts one chat" "$(chat_calls)" 1
check "relay update is a standard ok line" \
  "$(chat_text_is '✅ gantry · webhook · 1 service(s) updated: prd-news_svc-eng')" 1

run_relay RELAY_TYPE=failure RELAY_TRIGGER=hourly RELAY_BODY="$FAILED" \
  RELAY_TITLE='[gantry] 0 service(s) updated, 1 update failed'
check "relay failure joins the report lines" "$(chat_text_is "🔴 gantry · hourly · \
1 service(s) update failed: prd-news_svc-eng; 1 service(s) rollback failed: prd-news_svc-eng")" 1

run_relay RELAY_TYPE=info RELAY_BODY= \
  RELAY_TITLE='[gantry] 0 service(s) updated, no failures or errors'
check "relay falls back to the title" "$(chat_text_is \
  '✅ gantry · update · 0 service(s) updated, no failures or errors')" 1

run_relay RELAY_TYPE=warning RELAY_TRIGGER=hourly RELAY_BODY="$UPDATED"
check "relay warning is a warn line" "$(chat_text_has '⚠️ gantry · hourly · ')" 1

run_relay RELAY_TYPE=success RELAY_BODY="$UPDATED" CHAT_SECRET_DIR="$work/nosecret"
check "relay with empty webhook exits 0" "$status" 0
check "relay with empty webhook posts no chat" "$(chat_calls)" 0
check "missing webhook secret is logged" \
  "$(grep -c "^chat: no webhook in $work/nosecret/chat_webhook, message not sent$" "$work/out")" 1

run_relay RELAY_TYPE=success RELAY_BODY="$UPDATED" CHAT_SECRET_DIR="$work/secret-empty"
check "empty webhook secret posts no chat" "$(chat_calls)" 0

run_relay RELAY_TYPE=success RELAY_BODY="$UPDATED" CHAT_SECRET_DIR="$work/secret-nonl"
check "webhook secret with no final newline posts chat" "$(grep -c '^CHAT http://chat.test/hook$' "$log")" 1

run_relay RELAY_TYPE=success RELAY_BODY="$UPDATED"
check "curl reads the webhook from its config on stdin" "$(grep -c '^CHAT http://chat.test/hook$' "$log")" 1
check "webhook is not a curl argument" "$(grep -c '^URLARG .*chat\.test' "$log")" 0

: >"$log"
env -i PATH="$work/nocurl" FAKE_LOG="$log" CHAT_SECRET_DIR="$work/secrets" \
  RELAY_TYPE=success RELAY_TRIGGER=webhook RELAY_BODY="$UPDATED" \
  sh "$here/relay.sh" >"$work/out" 2>&1
check "relay without curl exits 0" "$?" 0
check "relay without curl posts with wget" "$(chat_calls)" 1
check "wget post sends JSON" \
  "$(grep -c '^H Content-Type: application/json; charset=UTF-8$' "$log")" 1
check "wget post is a standard ok line" \
  "$(chat_text_is '✅ gantry · webhook · 1 service(s) updated: prd-news_svc-eng')" 1

: >"$log"
env -i PATH="$work/nocurl" FAKE_LOG="$log" FAKE_WGET_FAIL=1 \
  CHAT_SECRET_DIR="$work/secret-alt" RELAY_TYPE=failure RELAY_BODY="$FAILED" \
  sh "$here/relay.sh" >"$work/out" 2>&1
check "relay with failed wget exits 0" "$?" 0
check "failed wget is logged" \
  "$(grep -c '^chat: Google Chat rejected the message (wget exit 1)$' "$work/out")" 1
check "failed wget keeps the webhook out of the output" "$(grep -c 'hook-secret' "$work/out")" 0
check "failed wget tries the card, then the text" "$(chat_calls)" 2

: >"$log"
env -i PATH="$work/nocurl" FAKE_LOG="$log" FAKE_WGET_CARD_FAIL=1 CHAT_SECRET_DIR="$work/secrets" \
  RELAY_TYPE=success RELAY_TRIGGER=webhook RELAY_BODY="$UPDATED" \
  sh "$here/relay.sh" >"$work/out" 2>&1
status=$?
check "wget: a rejected card is sent again as text" "$status:$(chat_calls):$(chat_second_text)" \
  "0:2:✅ *gantry* · webhook · 1 service(s) updated: prd-news_svc-eng"
check "wget: the rejected card is logged" \
  "$(grep -c '^chat: Google Chat rejected the card (wget exit 1), sending text$' "$work/out")" 1

run_relay RELAY_TYPE=success RELAY_TRIGGER=webhook RELAY_BODY="$UPDATED" FAKE_CARD_CODE=400
check "a rejected card is sent again as text" "$status:$(chat_calls):$(chat_second_text)" \
  "0:2:✅ *gantry* · webhook · 1 service(s) updated: prd-news_svc-eng"
check "the rejected card is logged" \
  "$(grep -c '^chat: Google Chat rejected the card (HTTP 400), sending text$' "$work/out")" 1

run_relay RELAY_TYPE=success RELAY_BODY="$UPDATED" FAKE_CHAT_CODE=400
check "rejected card and text exit 0" "$status" 0
check "rejected card and text are logged" \
  "$(grep -c '^chat: Google Chat rejected the message (HTTP 400)$' "$work/out")" 1

: >"$log"
(cd "$here" && env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
  CHAT_SECRET_DIR="$work/secrets" \
  sh -c '. ./lib.sh && chat_notify ok "<b>src & co" subject "a<b & c"') >"$work/out" 2>&1
check "header title stays plain text" "$(chat_card field title)" '✅ <b>src & co'
check "section text is escaped" "$(chat_card field body)" '<b>a&lt;b &amp; c</b>'
check "fallback text is plain" "$(chat_text_is '✅ <b>src & co · subject · a<b & c')" 1
check "no link gives no button" "$(chat_card field buttons)" ""

card_json() {
  : >"$log"
  (cd "$here" && env -i PATH="$work/bin:/usr/bin:/bin" sh -c '. ./chat.sh && chat_card_json "$@"' sh "$@") |
    sed 's/^/CHATDATA /' >"$log"
}

card_json fail 'a&<b' subj sum https://x.test run "$(printf 'one & two\nthree <x>')"
check "card title keeps &< as plain text" "$(chat_card field title)" '🔴 a&<b'
check "card details are escaped and joined by <br>" "$(chat_card field body)" \
  '<b>sum</b><br>one &amp; two<br>three &lt;x&gt;'
check "card button" "$(chat_card field buttons)" '[run](https://x.test)'

card_json fail src subj sum "" "" "$(printf 'stages\n  plays           success')"
check "card details keep their indent and column gaps" "$(chat_card field body)" \
  '<b>sum</b><br>stages<br>&nbsp; plays&nbsp; &nbsp; &nbsp; &nbsp; &nbsp;  success'

card_json ok src subj sum "" "" "hidden"
check "ok card has no details" "$(chat_card field body)" '<b>sum</b>'

card_json warn src subj "$(printf 'one\ntwo')" "" "" ""
check "summary is one line" "$(chat_text_is '⚠️ src · subj · one two')" 1

run_action() {
  : >"$log"
  (cd "$here" && env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
    GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 \
    WEBHOOK=http://chat.test/hook STATUS=fail SOURCE=src SUBJECT=subj SUMMARY=sum \
    DETAILS="$(printf 'd1\nd2')" LINK= LINK_LABEL= "$@" \
    bash -eo pipefail -c '. ./chat.sh && chat_action') >"$work/out" 2>&1
  status=$?
}

run_action
check "action posts one card" "$status:$(chat_calls)" "0:1"
check "action links the run by default" "$(chat_card field buttons)" '[run](https://github.com/o/r/actions/runs/9)'

run_action FAKE_CARD_CODE=400
check "action text fallback keeps today's line" "$(chat_second_text)" \
  "$(printf '🔴 *src* · subj · sum · <https://github.com/o/r/actions/runs/9|run>\nd1\nd2')"
check "action warns about the rejected card" "$(grep -c '^::warning::Google Chat rejected the card' "$work/out")" 1

run_action FAKE_CHAT_CODE=400
check "the action exits 0 when Chat rejects both posts" "$status:$(chat_calls)" "0:2"
check "action reports both rejections as an error" \
  "$(grep -c '^::error::Google Chat rejected the message (HTTP 400)' "$work/out")" 1

run_action WEBHOOK=
check "action with no webhook exits 0 and posts nothing" "$status:$(chat_calls)" "0:0"

run_action STATUS=maybe
check "action with an unknown status warns and posts a fail card" \
  "$status:$(grep -c '^::warning::notify-chat status must be ok, warn or fail' "$work/out"):$(chat_card field title)" "0:1:🔴 src"

cat >"$work/bin/docker" <<'EOF'
#!/bin/sh
printf 'DOCKER %s\n' "$*" >> "$FAKE_LOG"
[ -z "${FAKE_DOCKER_FAIL:-}" ] || exit 1
case "$*" in
  *label=swarm.cronjob.enable=true*) printf '%s\n' "${FAKE_CRON:-}" ;;
  "service ls"*)
    if [ -n "${FAKE_RECOVER:-}" ] && [ "$(grep -c '^DOCKER service ls --format' "$FAKE_LOG")" -gt 1 ]; then
      printf '%s\n' "$FAKE_RECOVER"
    else
      printf '%s\n' "${FAKE_SERVICES:-}"
    fi
    ;;
  "service ps"*) printf '%s\n' "${FAKE_TASKS:-}" ;;
  "service inspect"*) printf '%s\n' "${FAKE_INSPECT:-}" ;;
esac
EOF
chmod +x "$work/bin/docker"

cat >"$work/bin/sleep" <<'EOF'
#!/bin/sh
printf 'SLEEP %s\n' "$1" >> "$FAKE_LOG"
if [ -n "${FAKE_SLEEP_RM:-}" ]; then rm -f "$FAKE_SLEEP_RM"; fi
EOF
chmod +x "$work/bin/sleep"

run_swarm_check() {
  prefix=$1
  shift
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" "$@" \
    sh "$here/swarm-check.sh" $prefix >"$work/out" 2>&1
  status=$?
}

run_watchdog_swarm() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
    CHAT_SECRET_DIR="$work/secrets" "$@" \
    sh "$here/watchdog-swarm.sh" >"$work/out" 2>&1
  status=$?
}

run_watchdog_vxlan() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" FAKE_CHAT_URL="http://chat.test/hook" \
    CHAT_SECRET_DIR="$work/secrets" WATCHDOG_NET_DIR="$work/net" \
    NODE_NAME=api-1.stg "$@" \
    sh "$here/watchdog-vxlan.sh" >"$work/out" 2>&1
  status=$?
}

HEALTHY='stg-socrates_svc-socrates-bravo|replicated|3/3 (max 1 per node)
stg-socrates_svc-redis|global|3/3
oncall_svc-watchdog-vxlan|global|0/0'

run_swarm_check "" FAKE_SERVICES="$HEALTHY"
check "healthy swarm exits 0" "$status" 0
check "healthy swarm prints nothing" "$(cat "$work/out")" ""

run_swarm_check "" FAKE_SERVICES='stg-socrates_svc-socrates-bravo|replicated|2/3 (max 1 per node)'
check "replicated service below target exits 1" "$status" 1
check "replicated service below target is named" "$(cat "$work/out")" \
  "below target: stg-socrates_svc-socrates-bravo 2/3"

run_swarm_check "" FAKE_SERVICES='prd-socrates_svc-redis|global|2/3'
check "global service below target is named" "$(cat "$work/out")" \
  "below target: prd-socrates_svc-redis 2/3"

run_swarm_check "" FAKE_CRON='cron|oncall_svc-update' FAKE_SERVICES='oncall_svc-update|replicated|0/1'
check "cron service at 0/1 is not a finding" "$status" 0

run_swarm_check "" FAKE_SERVICES='gantry-1-13|replicated job|0/1 (1/1 completed)'
check "job service is not a finding" "$status" 0

run_swarm_check stg- FAKE_SERVICES='prd-api_svc-api-alpha|replicated|1/3
stg-api_svc-api-alpha|replicated|3/3'
check "prefix ignores other services" "$status" 0
check "prefix limits the task read" "$(grep -c '^DOCKER service ps .*prd-api' "$log")" 0
check "prefix keeps its own services in the task read" \
  "$(grep -c '^DOCKER service ps .*stg-api_svc-api-alpha' "$log")" 1

run_swarm_check "" FAKE_SERVICES="$HEALTHY" FAKE_TASKS='api-1|Rejected 5 seconds ago
api-1|Rejected less than a second ago
api-1|Rejected About a minute ago
api-2|Running 2 hours ago'
check "repeated rejections exit 1" "$status" 1
check "repeated rejections name the node" "$(cat "$work/out")" \
  "rejecting tasks: api-1 (3 in the last 15 min)"

run_swarm_check "" FAKE_SERVICES="$HEALTHY" FAKE_TASKS='api-1|Rejected 14 minutes ago
api-1|Rejected 14 minutes ago
api-2|Rejected 1 second ago'
check "two rejections are not repeated" "$status" 0

run_swarm_check "" FAKE_SERVICES="$HEALTHY" FAKE_TASKS='api-1|Rejected 15 minutes ago
api-1|Rejected 3 hours ago
api-1|Rejected About an hour ago
api-1|Rejected 2 days ago'
check "old rejections are not a finding" "$status" 0

run_swarm_check "" FAKE_DOCKER_FAIL=1
check "unreadable swarm exits 2" "$status" 2
check "unreadable swarm says so" "$(cat "$work/out")" "could not read the Swarm"

run_swarm_check_next() {
  : >"$log"
  env -i PATH="$work/bin:/usr/bin:/bin" FAKE_LOG="$log" SWARM_CHECK_NOW=$THU_0605 "$@" \
    sh "$here/swarm-check-next.sh" >"$work/out" 2>"$work/err"
  status=$?
}

BELOW='a|replicated|1/3'
run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|updating|$((THU_0605 - 14 * 60))"
check "next: updating under 15 min is silent" "$status" 0
check "next: updating under 15 min prints nothing" "$(cat "$work/out")" ""
check "next: logs how many services it checked" "$(cat "$work/err")" \
  "swarm-check-next: checked 1 services"

run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|rollback_started|$((THU_0605 - 60))"
check "next: rollback under 15 min is silent" "$status" 0

run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|updating|$((THU_0605 - 16 * 60))"
check "next: updating over 15 min exits 1" "$status" 1
check "next: updating over 15 min is named" "$(cat "$work/out")" "below target: a 1/3"

run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|paused|$((THU_0605 - 60))"
check "next: paused update is reported" "$(cat "$work/out")" "below target: a 1/3"

run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|rollback_completed|$((THU_0605 - 60))"
check "next: completed rollback is reported" "$(cat "$work/out")" "below target: a 1/3"

run_swarm_check_next FAKE_SERVICES="$BELOW" FAKE_INSPECT="u|a|"
check "next: service never updated is reported" "$(cat "$work/out")" "below target: a 1/3"

run_swarm_check_next FAKE_SERVICES="$HEALTHY" FAKE_INSPECT="u|stg-socrates_svc-redis|paused|$((THU_0605 - 60))"
check "next: full replicas with a paused update is silent" "$status" 0
check "next: full replicas are not inspected" "$(grep -c '^DOCKER service inspect' "$log")" 0

run_swarm_check_next FAKE_SERVICES='a|replicated|1/3
b|replicated|2/3' FAKE_INSPECT="u|a|updating|$((THU_0605 - 60))
u|b|paused|$((THU_0605 - 60))"
check "next: one service updating, one paused names only the paused one" \
  "$(cat "$work/out")" "below target: b 2/3"
check "next: inspects only services below target" \
  "$(grep -c '^DOCKER service inspect .* a b$' "$log")" 1

run_swarm_check_next FAKE_DOCKER_FAIL=1
check "next: unreadable swarm exits 2" "$status" 2

run_watchdog_swarm WATCHDOG_NOW=$SAT_0130 FAKE_SERVICES='a|replicated|1/3'
check "swarm watchdog is quiet in the window" "$status" 0
check "swarm watchdog reads nothing in the window" "$(grep -c '^DOCKER ' "$log")" 0

run_watchdog_swarm WATCHDOG_NOW=$THU_0605 FAKE_SERVICES="$HEALTHY"
check "healthy swarm watchdog exits 0" "$status" 0
check "healthy swarm watchdog posts nothing" "$(chat_calls)" 0
check "healthy swarm watchdog does not wait" "$(grep -c '^SLEEP ' "$log")" 0

run_watchdog_swarm WATCHDOG_NOW=$THU_0605 FAKE_SERVICES='a|replicated|1/3' FAKE_RECOVER='a|replicated|3/3'
check "recovered swarm watchdog exits 0" "$status" 0
check "recovered swarm watchdog posts nothing" "$(chat_calls)" 0
check "swarm watchdog waits before its second read" "$(grep -c '^SLEEP 60$' "$log")" 1

run_watchdog_swarm WATCHDOG_NOW=$THU_0605 FAKE_SERVICES='a|replicated|1/3
b|global|2/3'
check "broken swarm watchdog exits 1" "$status" 1
check "broken swarm watchdog posts once" "$(chat_calls)" 1
check "broken swarm watchdog is a standard fail line" \
  "$(chat_text_has '🔴 watchdog · swarm · below target: a 1/3; below target: b 2/3')" 1
check "broken swarm watchdog post is one line" "$(chat_lines)" 1

run_watchdog_swarm WATCHDOG_NOW=$THU_0605 FAKE_DOCKER_FAIL=1
check "unreadable swarm watchdog posts" "$(chat_text_has 'could not read the Swarm')" 1

mkdir -p "$work/net"
: >"$work/net/eth0"
: >"$work/net/docker_gwbridge"
: >"$work/net/vx-nothex-lhno1"
: >"$work/net/vx-001008-lhno1x"

run_watchdog_vxlan
check "no stray device exits 0" "$status" 0
check "no stray device posts nothing" "$(chat_calls)" 0

: >"$work/net/vx-001008-lhno1"
run_watchdog_vxlan
check "stray device exits 1" "$status" 1
check "stray device waits before its second read" "$(grep -c '^SLEEP 5$' "$log")" 1
check "stray device post names the node and device" \
  "$(chat_text_has '🔴 watchdog · api-1.stg · stray overlay device vx-001008-lhno1')" 1

run_watchdog_vxlan FAKE_SLEEP_RM="$work/net/vx-001008-lhno1"
check "device in transit exits 0" "$status" 0
check "device in transit posts nothing" "$(chat_calls)" 0

mkdir -p "$work/gbin"
cat >"$work/gbin/docker" <<'EOF'
#!/bin/sh
printf '%s %s\n' "$1" "$2" >> "$FAKE_LOG"
case "$1 $2" in
  "service create") printf '%s\n' "$*" >> "$FAKE_LOG.args"; echo "create-id"; exit "${FAKE_CREATE_RC:-0}" ;;
  "service ps")
    n=$(cat "$FAKE_LOG.n" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" > "$FAKE_LOG.n"
    state=$(echo "$FAKE_PS_STATES" | tr ',' '\n' | sed -n "${n}p")
    [ -n "$state" ] || state=$(echo "$FAKE_PS_STATES" | tr ',' '\n' | tail -n 1)
    echo "$state 3 seconds ago"
    exit 0 ;;
  "service logs") echo "gantry-log-line"; exit "${FAKE_LOGS_RC:-0}" ;;
  "service rm") exit "${FAKE_RM_RC:-0}" ;;
esac
EOF
cat >"$work/gbin/sleep" <<'EOF'
#!/bin/sh
printf 'sleep %s\n' "$1" >> "$FAKE_LOG"
EOF
chmod +x "$work/gbin/docker" "$work/gbin/sleep"

run_gantry() {
  : >"$log"
  rm -f "$log.n" "$log.args"
  env -i PATH="$work/gbin:/usr/bin:/bin" FAKE_LOG="$log" "$@" \
    sh "$here/../run_gantry.sh" test-arg >"$work/out" 2>&1
  status=$?
}

run_gantry FAKE_PS_STATES=Running,Running,Complete
check "gantry complete exits 0" "$status" 0
check "gantry complete polls until the state is Complete" "$(grep -c '^service ps$' "$log")" 3
check "gantry complete sleeps between polls" "$(grep -c '^sleep 5$' "$log")" 2
check "gantry complete prints the job logs" "$(grep -c '^gantry-log-line$' "$work/out")" 1
check "gantry complete removes the job" "$(grep -c '^service rm$' "$log")" 1
check "gantry job does not restart a failed task" "$(grep -c -e '--restart-condition none' "$log.args")" 1
check "gantry job is created detached" "$(grep -c -e ' --detach ' "$log.args")" 1

run_gantry FAKE_PS_STATES=Running,Failed
check "gantry failed task exits 1" "$status" 1
check "gantry failed task prints the job logs" "$(grep -c '^gantry-log-line$' "$work/out")" 1
check "gantry failed task removes the job" "$(grep -c '^service rm$' "$log")" 1

run_gantry FAKE_PS_STATES=Rejected
check "gantry rejected task exits 1" "$status" 1
check "gantry rejected task removes the job" "$(grep -c '^service rm$' "$log")" 1

run_gantry FAKE_PS_STATES=Running,Shutdown
check "gantry shutdown task exits 1" "$status" 1

run_gantry FAKE_PS_STATES=Running GANTRY_JOB_DEADLINE=10 GANTRY_JOB_POLL=5
check "gantry deadline exits 2" "$status" 2
check "gantry deadline says the result is unknown" \
  "$(grep -c '^Gantry still running after 10 s; result unknown$' "$work/out")" 1
check "gantry deadline names the job it left running" "$(grep -c '^Gantry job gantry-.* left running$' "$work/out")" 1
check "gantry deadline does not remove the job" "$(grep -c '^service rm$' "$log")" 0
check "gantry deadline does not read the logs" "$(grep -c '^service logs$' "$log")" 0

run_gantry FAKE_CREATE_RC=3 FAKE_PS_STATES=Complete
check "gantry create failure keeps the create exit code" "$status" 3
check "gantry create failure does not poll" "$(grep -c '^service ps$' "$log")" 0

run_gantry FAKE_PS_STATES=Complete FAKE_LOGS_RC=1 FAKE_RM_RC=1
check "log and rm failure do not hide success" "$status" 0

run_gantry FAKE_PS_STATES=Failed FAKE_LOGS_RC=1 FAKE_RM_RC=1
check "log and rm failure do not hide the failure" "$status" 1

mkdir -p "$work/dbin"
cat >"$work/dbin/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG.args"
after=
[ -f "$FAKE_LOG.updated" ] && after=1
case "$1 $2" in
  "service inspect")
    if [ -n "${FAKE_INSPECT_ERR:-}" ]; then
      printf '%s\n' "$FAKE_INSPECT_ERR" | tr '_' ' ' >&2
      exit 1
    fi
    case "$4" in
      *ContainerSpec.Image*)
        if [ -n "$after" ]; then echo "${FAKE_IMAGE_AFTER:-$FAKE_IMAGE}"; else echo "$FAKE_IMAGE"; fi ;;
      *ContainerSpec.Env*) printf '%s\n' "${FAKE_ENV:-}" | tr ',' '\n' ;;
      *UpdateStatus.State*)
        if [ -z "$after" ]; then echo "${FAKE_STATE:-}"; exit 0; fi
        reads=$(( $(cat "$FAKE_LOG.reads" 2>/dev/null || echo 0) + 1 ))
        echo "$reads" > "$FAKE_LOG.reads"
        if [ "$reads" -le "${FAKE_UPDATING_READS:-0}" ]; then echo updating; exit 0; fi
        echo "${FAKE_STATE_AFTER:-completed}" ;;
      *UpdateStatus.Message*) echo "${FAKE_MESSAGE:-}" | tr '_' ' ' ;;
      *) exit 98 ;;
    esac
    exit 0 ;;
  "service update")
    echo update >> "$FAKE_LOG"
    sleep "${FAKE_UPDATE_SLEEP:-0}"
    : > "$FAKE_LOG.updated"
    exit "${FAKE_UPDATE_RC:-0}" ;;
esac
exit 99
EOF
cat >"$work/dbin/timeout" <<'EOF'
#!/bin/sh
printf 'timeout %s\n' "$1" >> "$FAKE_LOG"
shift
if [ -n "${FAKE_TIMEOUT_RC:-}" ]; then
  : > "$FAKE_LOG.updated"
  exit "$FAKE_TIMEOUT_RC"
fi
exec "$@"
EOF
chmod +x "$work/dbin/docker" "$work/dbin/timeout"

api_repo=registry.digitalocean.com/fcc/org/learn-api
client_repo=registry.digitalocean.com/fcc/dev/learn-client
old_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
new_digest=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
sha=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
old_version=abc1234-20261215-0900
new_version=def5678-20261216-1200
api_running="$api_repo:$old_version@$old_digest"
api_new="$api_repo@$new_digest"
client_new="$client_repo@$new_digest"
api_env_new="DEPLOYMENT_VERSION=$new_version,FCC_API_LOG_LEVEL=info,MONGOHQ_URL=secret-value"
fake=""

run_deploy() {
  : >"$log"
  rm -f "$log.args" "$log.updated" "$log.reads"
  # shellcheck disable=SC2086
  env -i PATH="$work/dbin:/usr/bin:/bin" FAKE_LOG="$log" \
    FAKE_IMAGE="$api_running" \
    FAKE_ENV="DEPLOYMENT_VERSION=$old_version,FCC_API_LOG_LEVEL=info,MONGOHQ_URL=secret-value" \
    $fake sh "$here/../deploy_service.sh" "$@" >"$work/out" 2>&1
  status=$?
  fake=""
}

updates() { grep -c '^update$' "$log"; }
inspects() {
  touch "$log.args"
  grep -c '^service inspect' "$log.args"
}
update_has() { grep '^service update' "$log.args" | grep -c -F -e "$1"; }
said() { grep -c -F -e "$1" "$work/out"; }

fake="FAKE_IMAGE_AFTER=$api_new"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "deploy api exits 0" "$status" 0
check "deploy api updates once" "$(updates)" 1
check "deploy api waits for the rollout" "$(update_has '--detach=false')" 1
check "deploy api forwards the registry login" "$(update_has '--with-registry-auth')" 1
check "deploy api sets the digest" "$(update_has "--image $api_new")" 1
check "deploy api sets the version" "$(update_has "--env-add DEPLOYMENT_VERSION=$new_version")" 1
check "deploy api sets the log level" "$(update_has '--env-add FCC_API_LOG_LEVEL=info')" 1
check "deploy api sets no client env" "$(update_has 'CLIENT_RELEASE')" 0
check "deploy api runs under the default deadline" "$(grep -c '^timeout 1500$' "$log")" 1
check "deploy api prints no other env value" "$(said 'secret-value')" 0

fake="FAKE_IMAGE=$client_repo:$old_version@$old_digest FAKE_IMAGE_AFTER=$client_new FAKE_ENV=CLIENT_LANG=eng"
run_deploy stg stg-client-eng_web "$client_new" "$new_version" "" stg-release-49728691052-2 "$sha"
check "deploy client exits 0" "$status" 0
check "deploy client sets the release" "$(update_has '--env-add CLIENT_RELEASE=stg-release-49728691052-2')" 1
check "deploy client sets the release sha256" "$(update_has "--env-add CLIENT_RELEASE_SHA256=$sha")" 1
check "deploy client sets the version" "$(update_has "--env-add DEPLOYMENT_VERSION=$new_version")" 1
check "deploy client sets no log level" "$(update_has 'FCC_API_LOG_LEVEL')" 0

run_deploy stg prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "staging hook refuses a production service" "$status" 1
check "staging hook does not read a production service" "$(inspects)" 0

run_deploy prd prd-news_svc-eng "$api_new" "$new_version" info "" ""
check "deploy refuses a service of another stack" "$status" 1
check "deploy refuses another stack before any docker call" "$(inspects)" 0

run_deploy dev dev-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "deploy refuses an unknown environment" "$status" 1

run_deploy prd prd-api_svc-api-alpha "registry.example.com/fcc/org/learn-api@$new_digest" "$new_version" info "" ""
check "deploy refuses another registry" "$status" 1
check "deploy refuses another registry without an update" "$(updates)" 0

refused() {
  check "$1 exits 1" "$status" 1
  check "$1 does not update" "$(updates)" 0
  check "$1 says why" "$(said "refused: $2")" 1
}

run_deploy prd prd-api_svc-api-alpha "$client_repo@$new_digest" "$new_version" info "" ""
refused "deploy refuses another repository" "$client_repo is not the repository"

run_deploy prd prd-api_svc-api-alpha "$api_repo:latest" "$new_version" info "" ""
refused "deploy refuses a tag in place of a digest" "the image must be"

run_deploy prd prd-api_svc-api-alpha "$api_new" "" info "" ""
refused "deploy refuses an empty version" "the version must be"

run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" "" "" ""
refused "deploy api refuses an empty log level" "the log level must be"

run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" trace "" ""
refused "deploy api refuses a log level out of the list" "the log level must be"

run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info prd-release-1-1 "$sha"
refused "deploy api refuses a client release" "a release is for a client service"

client_fake="FAKE_IMAGE=$client_repo:$old_version@$old_digest"

fake=$client_fake
run_deploy stg stg-client-eng_web "$client_new" "$new_version" debug stg-release-1-1 "$sha"
refused "deploy client refuses a log level" "a log level is for an api service"

fake=$client_fake
run_deploy stg stg-client-eng_web "$client_new" "$new_version" "" prd-release-1-1 "$sha"
refused "deploy client refuses a release of the other environment" "the release must be stg-release"

fake=$client_fake
run_deploy stg stg-client-eng_web "$client_new" "$new_version" "" stg-release-1-1 ""
refused "deploy client refuses an empty sha256" "the release sha256 must be"

for svc in stg-api_svc-api-alphax xstg-api_svc-api-alpha stg-client-engx_web; do
  run_deploy stg "$svc" "$api_new" "$new_version" info "" ""
  refused "deploy refuses the near miss $svc" "$svc is not a stg"
done

run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" infox "" ""
refused "deploy api refuses a log level with a suffix" "the log level must be"

fake=$client_fake
run_deploy stg stg-client-eng_web "$client_new" "$new_version" "" stg-release-1-1x "$sha"
refused "deploy client refuses a release with a suffix" "the release must be stg-release"

fake=$client_fake
run_deploy stg stg-client-eng_web "$client_new" "$new_version" "" stg-release-1-1 "${sha}c"
refused "deploy client refuses a sha256 of 65 characters" "the release sha256 must be"

run_deploy prd --force "$api_new" "$new_version" info "" ""
refused "deploy refuses an option as the service" "--force is not a prd"

run_deploy prd prd-api_svc-api-alpha "$api_new;rm" "$new_version" info "" ""
refused "deploy refuses a shell character in the image" "the image must be"

run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version
--force" info "" ""
refused "deploy refuses a newline in a value" "the version must be"

fake="FAKE_INSPECT_ERR=Error:_no_such_service:_prd-api_svc-api-alpha"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "missing service exits 1" "$status" 1
check "missing service names the stack deploy runbook" "$(said 'run the stack deploy runbook')" 1
check "missing service does not update" "$(updates)" 0

fake="FAKE_INSPECT_ERR=permission_denied_while_trying_to_connect"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "docker error exits 1" "$status" 1
check "docker error prints the error" "$(said 'permission denied while trying to connect')" 1
check "docker error does not name the runbook" "$(said 'runbook')" 0

fake="FAKE_STATE_AFTER=rollback_completed FAKE_MESSAGE=rollback_completed"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "rolled-back update exits 1" "$status" 1
check "rolled-back update names the state" "$(said 'rollback_completed')" 1

fake="FAKE_STATE_AFTER=paused FAKE_IMAGE_AFTER=$api_new"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "paused update exits 1" "$status" 1

fake="FAKE_STATE_AFTER=completed"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "completed update with the old image exits 1" "$status" 1

fake="FAKE_UPDATING_READS=3 FAKE_IMAGE_AFTER=$api_new DEPLOY_POLL=0"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "update still in its monitor window exits 0 once completed" "$status" 0
check "update still in its monitor window says deployed" "$(said "deployed $api_new to prd-api_svc-api-alpha")" 1
check "update still in its monitor window reads the state until completed" "$(cat "$log.reads")" 4

fake="FAKE_UPDATING_READS=2 FAKE_STATE_AFTER=rollback_completed FAKE_MESSAGE=rollback_completed DEPLOY_POLL=0"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "rollback after the monitor window exits 1" "$status" 1
check "rollback after the monitor window names the state" "$(said 'rollback_completed')" 1

fake="FAKE_UPDATING_READS=100000 FAKE_IMAGE_AFTER=$api_new DEPLOY_POLL=1 DEPLOY_DEADLINE=2"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "update still updating at the deadline exits 2" "$status" 2
check "update still updating at the deadline says the result is unknown" "$(said 'result unknown after 2 s')" 1

fake="FAKE_UPDATING_READS=100000 FAKE_IMAGE_AFTER=$api_new FAKE_UPDATE_SLEEP=2 DEPLOY_POLL=1 DEPLOY_DEADLINE=2"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "deadline counts from before the update" "$status" 2
check "deadline spent in the update leaves no poll" "$(cat "$log.reads")" 1

fake="FAKE_UPDATE_RC=1"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "failed update command exits 1" "$status" 1

fake="FAKE_TIMEOUT_RC=143 DEPLOY_DEADLINE=30"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "deadline exits 2" "$status" 2
check "deadline uses DEPLOY_DEADLINE" "$(grep -c '^timeout 30$' "$log")" 1
check "deadline says the result is unknown" "$(said 'result unknown after 30 s')" 1

fake="FAKE_TIMEOUT_RC=124"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
check "deadline exit 124 also exits 2" "$status" 2

for state in "" completed; do
  fake="FAKE_IMAGE=$api_new FAKE_ENV=$api_env_new FAKE_STATE=$state"
  run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
  check "same request in state [$state] exits 0" "$status" 0
  check "same request in state [$state] does not update" "$(updates)" 0
  check "same request in state [$state] says already running" "$(said 'already running')" 1
  check "same request in state [$state] prints no other env value" "$(said 'secret-value')" 0
done

for state in updating rollback_started; do
  fake="FAKE_IMAGE=$api_new FAKE_ENV=$api_env_new FAKE_STATE=$state"
  run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
  check "same request in state $state exits 2" "$status" 2
  check "same request in state $state does not update" "$(updates)" 0
done

for state in rollback_completed paused; do
  fake="FAKE_IMAGE=$api_new FAKE_ENV=$api_env_new FAKE_STATE=$state"
  run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" info "" ""
  check "same request in state $state exits 1" "$status" 1
done

fake="FAKE_IMAGE=$api_new FAKE_ENV=$api_env_new FAKE_IMAGE_AFTER=$api_new"
run_deploy prd prd-api_svc-api-alpha "$api_new" "$new_version" debug "" ""
check "same image with a new log level updates" "$(updates)" 1
check "same image with a new log level exits 0" "$status" 0

if [ "$failures" -gt 0 ]; then
  printf '%s check(s) failed\n' "$failures"
  exit 1
fi
echo "all checks passed"
