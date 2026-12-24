#!/usr/bin/env bash
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/app-chart-version.sh
chart=k3s/shared/charts/app

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=example GIT_AUTHOR_EMAIL=example@example.invalid
export GIT_COMMITTER_NAME=example GIT_COMMITTER_EMAIL=example@example.invalid

mkdir "$dir/bin"
cat >"$dir/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=/dev/null
url=
while [ $# -gt 0 ]; do
  case $1 in
  -o) out=$2 && shift ;;
  -w | -H | -K) shift ;;
  https://*) url=$1 ;;
  esac
  shift
done
cat >/dev/null
case $url in
https://ghcr.io/token?*)
  code=$LOGIN_CODE
  jq -n '{token: "example"}' >"$out"
  ;;
https://ghcr.io/v2/freecodecamp/charts/app/manifests/0.1.0) code=$MANIFEST_CODE ;;
*) code=418 ;;
esac
if [ "$code" = none ]; then
  printf 000
  exit 7
fi
printf '%s' "$code"
EOF
chmod +x "$dir/bin/curl"

fail=0
expect() {
  local name=$1 want=$2 text=$3 status=0 output
  shift 3
  output=$("$@" 2>&1) || status=$?
  if [ "$status" = "$want" ] && [[ $output == *"$text"* ]]; then
    echo "ok: $name"
  else
    echo "FAIL: $name: exit $status, want $want with '$text', got: $output"
    fail=1
  fi
}

repo() {
  cd "$dir"
  rm -rf "$dir/repo"
  git init -q "$dir/repo"
  cd "$dir/repo"
  git commit -q --allow-empty -m empty
}

save() {
  git add -A
  git commit -q -m "$1"
}

write_chart() {
  mkdir -p "$chart/templates" "$chart/tests" "$chart/examples"
  printf 'apiVersion: v2\nname: app\nversion: %s\n' "$1" >"$chart/Chart.yaml"
}

published() {
  env PATH="$dir/bin:$PATH" GHCR_TOKEN=example LOGIN_CODE="$1" MANIFEST_CODE="$2" bash "$script" published
}

repo
write_chart 0.1.0

expect "a free version goes on" 0 "0.1.0 is not published" published 200 404
expect "a published version stops" 1 "bump the version in Chart.yaml" published 200 200
expect "a refused lookup stops" 1 "answered 403" published 200 403
expect "a registry fault stops" 1 "answered 500" published 200 500
expect "no connection stops" 1 "answered 000" published 200 none
expect "a refused login stops" 1 "login answered 403" published 403 404
expect "no connection at login stops" 1 "login answered 000" published none 404

for version in '"0.1.0"' 0.1.0+a 0.1 01.1.0 '0.1.0 # note'; do
  write_chart "$version"
  expect "the spelling $version stops" 1 "must be three plain numbers" published 200 404
done

change() {
  repo
  write_chart 0.1.0
  echo one >"$chart/templates/a.yaml"
  echo one >"$chart/values.yaml"
  save base
  git tag base
}

bumped() {
  bash "$script" bumped "${1:-base}"
}

change
echo two >"$chart/templates/a.yaml"
save change
expect "a changed template without a new version fails" 1 "bump the version in Chart.yaml" bumped

write_chart 0.1.1
save bump
expect "a changed template with a new version passes" 0 "0.1.0 to 0.1.1" bumped

change
echo two >"$chart/values.yaml"
save change
expect "changed values without a new version fail" 1 "bump the version in Chart.yaml" bumped

change
git mv "$chart/templates/a.yaml" "$chart/tests/a.yaml"
save change
expect "a template moved out of the package fails" 1 "bump the version in Chart.yaml" bumped

change
echo two >"$chart/tests/a_test.yaml"
echo two >"$chart/examples/a.yaml"
save change
expect "changed tests and examples need no new version" 0 "no packaged file changed" bumped

change
echo two >README.md
save change
expect "a change outside the chart needs no new version" 0 "no packaged file changed" bumped

change
write_chart '"0.1.0"'
save change
expect "the same version in quotes fails" 1 "must be three plain numbers" bumped

repo
git tag base
write_chart 0.1.0
save chart
expect "a new chart passes" 0 "new chart" bumped

expect "an unknown base fails" 128 "no-such-ref" bumped no-such-ref

exit "$fail"
