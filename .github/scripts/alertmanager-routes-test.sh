#!/usr/bin/env bash
set -euo pipefail

values=${1:-k3s/ops-o11y-vultr/apps/victoria-metrics/charts/victoria-metrics-k8s-stack/values.yaml}
am_image=prom/alertmanager:v0.34.0@sha256:690c7b525f4367aa91f73e2f91c632206d32e97c6384bdbf2fb7a861b420340d
yq_image=mikefarah/yq:4.55.1@sha256:fa87b3ad7c976c0bed64906caf15d7038da29b47d70259a613aa7694de6dc71b

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
chmod 755 "$dir"

docker run --rm -i "$yq_image" '.alertmanager.config' <"$values" >"$dir/alertmanager.yml"

amtool() {
  docker run --rm -v "$dir:/c:ro" --entrypoint amtool "$am_image" "$@"
}

amtool check-config /c/alertmanager.yml

fail=0
while read -r want rest; do
  read -ra labels <<<"$rest"
  if amtool config routes test --config.file=/c/alertmanager.yml \
    --verify.receivers="$want" "${labels[@]}" >/dev/null; then
    echo "ok: ${labels[*]} -> $want"
  else
    echo "FAIL: ${labels[*]} must go to $want"
    fail=1
  fi
done <<'EOF'
blackhole alertname=Watchdog
blackhole alertname=HostDown env=tst
blackhole alertname=NginxVmDown env=tst role=pxy
blackhole alertname=DRILL-HostDown drill=true env=tst
google_chat alertname=HostDown env=prd
google_chat alertname=HostDown env=stg
google_chat alertname=VultrMetricsPushDown
google_chat_drill alertname=DRILL-HostDown drill=true
EOF

exit "$fail"
