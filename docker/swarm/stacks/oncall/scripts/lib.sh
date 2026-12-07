# shellcheck shell=sh source-path=SCRIPTDIR source=chat.sh
. "$(dirname "$0")/chat.sh"

utc_clock() {
  date -u -d "@$1" '+%u %H' 2>/dev/null || date -u -r "$1" '+%u %H'
}

in_window() {
  clock=$(utc_clock "$1")
  case "${clock% *}" in
  3 | 6) [ "${clock#* }" -lt "${2:-6}" ] ;;
  *) return 1 ;;
  esac
}

ascii_excerpt() {
  head -c "$2" "$1" | LC_ALL=C tr -cd '\n\040-\176'
}

read_chat_url() {
  chat_file="${CHAT_SECRET_DIR:-/run/secrets}/chat_webhook"
  chat_url=
  [ -r "$chat_file" ] || return 0
  read -r chat_url <"$chat_file" || :
}

chat_notify() {
  read_chat_url
  if [ -z "$chat_url" ]; then
    printf 'chat: no webhook in %s, message not sent\n' "$chat_file" >&2
    return 0
  fi
  chat_send "$chat_url" "$1" "$2" "$3" "$4" "${5:-}" "${6:-open}" "" || :
}
