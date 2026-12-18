#!/usr/bin/env bash
set -euo pipefail

app=${1:-k3s/ops-o11y-vultr/apps/victoria-metrics/application.yaml}
values=${2:-k3s/ops-o11y-vultr/apps/victoria-metrics/charts/victoria-metrics-k8s-stack/values.yaml}
routes_test=${3:-.github/scripts/alertmanager-routes-test.sh}

warn() {
  echo "::warning file=$routes_test,line=${line:-1}::$1"
  exit 0
}

source_of_chart='.spec.sources[] | select(.chart == "victoria-metrics-k8s-stack")'
chart=$(yq "[$source_of_chart] | select(length == 1) | .[0].targetRevision" "$app")
repo=$(yq "[$source_of_chart] | select(length == 1) | .[0].repoURL" "$app")
[ -n "$chart" ] && [ -n "$repo" ] || warn "$app needs one victoria-metrics-k8s-stack source."

pin=$(grep -n -oE 'prom/alertmanager:[^@]+' "$routes_test" | head -n 1) ||
  warn "$routes_test has no prom/alertmanager image."
line=${pin%%:*}
tested=${pin##*:}

nonempty='select(. != null and . != "")'
live=$(yq "[(.alertmanager.spec.image.tag | $nonempty), (.global.versions.alertmanager | $nonempty)] | .[0] // \"\"" "$values")
if [ -z "$live" ]; then
  chart_values=$(helm show values victoria-metrics-k8s-stack --repo "$repo" --version "$chart") ||
    warn "helm cannot read chart $chart, so the Alertmanager version is not checked."
  live=$(yq ".global.versions.alertmanager | $nonempty" <<<"$chart_values")
fi

for version in "$live" "$tested"; do
  [[ $version =~ ^v?[0-9A-Za-z._-]+$ ]] ||
    warn "No Alertmanager version to compare in chart $chart or $routes_test."
done

if [ "$live" = "$tested" ]; then
  echo "ok: chart $chart runs Alertmanager $live, the routes test uses $tested"
else
  warn "Chart $chart runs Alertmanager $live, but the routes test uses $tested. Move the prom/alertmanager image in $routes_test to $live, with the digest of $live."
fi
