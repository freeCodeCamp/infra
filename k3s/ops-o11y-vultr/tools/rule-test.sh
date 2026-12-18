#!/usr/bin/env bash
set -euo pipefail

# Unit tests for the metric alert rules, with vmalert-tool:
# https://docs.victoriametrics.com/victoriametrics/vmalert-tool/
# The script runs each rule-tests/test-*.yaml file. A test file names the rule
# files it needs by their file names in cluster/victoria-metrics/ (the spec of
# each VMRule is the rule file).

here=$(cd "$(dirname "$0")" && pwd)
rules=$here/../cluster/victoria-metrics
image=victoriametrics/vmalert-tool:v1.154.0@sha256:f7625a4441ab53a08c7aed5464149ce962fe00f91b5da75c911df56c09e3c2e7

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

for file in "$rules"/vmrule-*.yaml; do
  yq -e '.spec' "$file" >"$work/$(basename "$file")"
done
cp "$here"/rule-tests/*.yaml "$work/"

docker run --rm -v "$work:/w:ro" -w /w "$image" unittest --files='/w/test-*.yaml'
