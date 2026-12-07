# shellcheck shell=sh

json_string() {
  printf '%s' "$1" |
    tr -d '\001-\011\013-\037' |
    sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' |
    awk 'BEGIN { ORS = ""; print "\"" } NR > 1 { print "\\n" } { print } END { print "\"" }'
}

html_lines() {
  printf '%s' "$1" |
    sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/  /\&nbsp; /g' |
    awk 'NR > 1 { printf "<br>" } { printf "%s", $0 }'
}

one_line() {
  printf '%s' "$1" | tr '\n\r\t' '   ' | tr -s ' '
}

chat_icon() {
  case "$1" in
  ok) printf '✅' ;;
  warn) printf '⚠️' ;;
  *) printf '🔴' ;;
  esac
}

chat_card_json() {
  _chat_title="$(chat_icon "$1") $(one_line "$2")"
  _chat_subtitle=$(one_line "$3")
  _chat_summary=$(one_line "$4")
  _chat_body="<b>$(html_lines "$_chat_summary")</b>"
  if [ "$1" != ok ] && [ -n "${7:-}" ]; then
    _chat_body="$_chat_body<br>$(html_lines "$7")"
  fi
  _chat_widgets="{\"textParagraph\":{\"text\":$(json_string "$_chat_body")}}"
  if [ -n "${5:-}" ]; then
    _chat_widgets="$_chat_widgets,{\"buttonList\":{\"buttons\":[{\"text\":$(json_string "${6:-open}"),\"onClick\":{\"openLink\":{\"url\":$(json_string "$5")}}}]}}"
  fi
  printf '{"fallbackText":%s,"cardsV2":[{"cardId":"alert","card":{"header":{"title":%s,"subtitle":%s},"sections":[{"widgets":[%s]}]}}]}\n' \
    "$(json_string "$_chat_title · $_chat_subtitle · $_chat_summary")" \
    "$(json_string "$_chat_title")" "$(json_string "$_chat_subtitle")" "$_chat_widgets"
}

text_safe() {
  one_line "$1" | tr -d '<>'
}

chat_text_json() {
  _chat_text="$(chat_icon "$1") *$(text_safe "$2")* · $(text_safe "$3") · $(text_safe "$4")"
  if [ -n "${5:-}" ]; then
    _chat_text="$_chat_text · <$5|$(text_safe "${6:-open}")>"
  fi
  if [ "$1" != ok ] && [ -n "${7:-}" ]; then
    _chat_text="$_chat_text
$(printf '%s' "$7" | tr -d '<>')"
  fi
  printf '{"text":%s}\n' "$(json_string "$_chat_text")"
}

chat_post_json() {
  if ! command -v curl >/dev/null 2>&1; then
    wget -q -O /dev/null -T 30 \
      --header 'Content-Type: application/json; charset=UTF-8' \
      --post-data "$2" "$1" 2>/dev/null || {
        chat_why="wget exit $?"
        return 1
      }
    return 0
  fi
  _chat_code=$(printf 'url = "%s"\n' "$1" |
    curl -s -o "${CHAT_RESPONSE:-/dev/null}" -w '%{http_code}' -X POST \
      -H 'Content-Type: application/json; charset=UTF-8' \
      --max-time 30 --retry 2 \
      -d "$2" \
      -K - || true)
  case "$_chat_code" in
  2??) return 0 ;;
  '' | *[!0-9]*) _chat_code=000 ;;
  esac
  chat_why="HTTP $_chat_code"
  if [ -s "${CHAT_RESPONSE:-}" ]; then
    head -c 500 "$CHAT_RESPONSE" >&2
    echo >&2
  fi
  return 1
}

chat_send() {
  _chat_url=$1
  shift
  chat_sent=card
  if chat_post_json "$_chat_url" "$(chat_card_json "$@")"; then
    return 0
  fi
  chat_card_why=$chat_why
  printf 'chat: Google Chat rejected the card (%s), sending text\n' "$chat_why" >&2
  chat_sent=text
  if chat_post_json "$_chat_url" "$(chat_text_json "$@")"; then
    return 0
  fi
  chat_sent=
  printf 'chat: Google Chat rejected the message (%s)\n' "$chat_why" >&2
  return 1
}

chat_action() {
  if [ -z "${WEBHOOK:-}" ]; then
    echo "::warning::GOOGLE_CHAT_WEBHOOK is empty -- no chat message sent"
    return 0
  fi
  case "${STATUS:-}" in
  ok | warn | fail) ;;
  *) echo "::warning::notify-chat status must be ok, warn or fail, got '${STATUS:-}'" ;;
  esac
  _chat_link=${LINK:-${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}}
  CHAT_RESPONSE=$(mktemp)
  if chat_send "$WEBHOOK" "${STATUS:-}" "${SOURCE:-}" "${SUBJECT:-}" "${SUMMARY:-}" \
    "$_chat_link" "${LINK_LABEL:-run}" "${DETAILS:-}"; then
    if [ "$chat_sent" = text ]; then
      echo "::warning::Google Chat rejected the card ($chat_card_why) and accepted the text"
    else
      echo "Google Chat accepted the card"
    fi
  else
    echo "::error::Google Chat rejected the message ($chat_why) -- the run result is unaffected"
  fi
  rm -f "$CHAT_RESPONSE"
  return 0
}
