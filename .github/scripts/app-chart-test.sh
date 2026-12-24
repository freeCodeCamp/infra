#!/usr/bin/env bash
set -euo pipefail

chart=${1:-k3s/shared/charts/app}
unittest_image=helmunittest/helm-unittest:4.3.2-1.3.0@sha256:417b0cd795f7448a0489d4434997b032074a8c89268abc35f37a334621dd224e
kube_version=1.36.4

for values in "$chart"/examples/*.yaml; do
  helm lint --quiet --kube-version "$kube_version" "$chart" -f "$values"
done

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp -R "$chart/." "$dir"
chmod -R a+rwX "$dir"
docker run --rm -v "$dir:/apps" "$unittest_image" .

for values in "$chart"/examples/*.yaml; do
  name=$(basename "$values" .yaml)
  echo "kubeconform: $name"
  helm template "$name" "$chart" --kube-version "$kube_version" -f "$values" |
    kubeconform \
      -summary \
      -strict \
      -kubernetes-version "$kube_version" \
      -schema-location default \
      -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
done
