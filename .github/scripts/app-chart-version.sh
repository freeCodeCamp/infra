#!/usr/bin/env bash
set -euo pipefail

chart=k3s/shared/charts/app
repository=freecodecamp/charts/app

usage() {
  echo "usage: app-chart-version.sh published | bumped <base>" >&2
  exit 2
}

version_in() {
  sed -n 's/^version:[[:space:]]*//p'
}

stop() {
  echo "$1" >&2
  exit 1
}

require_plain() {
  local number='(0|[1-9][0-9]*)'
  [[ $1 =~ ^$number\.$number\.$number$ ]] ||
    stop "the version in Chart.yaml must be three plain numbers, not: $1"
}

published() {
  local version status token
  version=$(version_in <"$chart/Chart.yaml")
  require_plain "$version"

  reply=$(mktemp)
  trap 'rm -f "$reply"' EXIT
  status=$(printf 'user = "token:%s"\n' "${GHCR_TOKEN:?}" |
    curl -sS -K - -o "$reply" -w '%{http_code}' \
      "https://ghcr.io/token?service=ghcr.io&scope=repository:${repository}:pull,push") || status=000
  [ "$status" = 200 ] || stop "registry login answered $status: not publishing"
  token=$(jq -er '.token' "$reply")

  status=$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -sS -K - -o /dev/null -w '%{http_code}' \
      -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
      "https://ghcr.io/v2/${repository}/manifests/${version}") || status=000

  case $status in
  404) echo "version $version is not published" ;;
  200) stop "version $version is published: bump the version in Chart.yaml" ;;
  *) stop "registry answered $status for version $version: not publishing" ;;
  esac
}

bumped() {
  local base=$1 changed old new
  git cat-file -e "${base}^{commit}"
  changed=$(git diff --no-renames --name-only "${base}...HEAD" -- \
    "$chart" ":(exclude)$chart/tests" ":(exclude)$chart/examples")
  if [ -z "$changed" ]; then
    echo "no packaged file changed"
    return
  fi
  new=$(git show "HEAD:$chart/Chart.yaml" | version_in)
  require_plain "$new"
  if ! git cat-file -e "${base}:$chart/Chart.yaml" 2>/dev/null; then
    echo "new chart"
    return
  fi
  old=$(git show "${base}:$chart/Chart.yaml" | version_in)
  [ "$old" != "$new" ] || stop "packaged files changed: bump the version in Chart.yaml (still $old)"
  echo "version goes from $old to $new"
}

case "${1:-}" in
published) published ;;
bumped) bumped "${2:?}" ;;
*) usage ;;
esac
