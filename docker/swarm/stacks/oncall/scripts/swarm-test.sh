#!/usr/bin/env bash
# shellcheck disable=SC2016 # the healthcheck expands in the container
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
host=${SWARM_TEST_HOST:-deploy-hook-swarm-test}
service=stg-api_svc-api-alpha
old=curlimages/curl:8.11.0
new=curlimages/curl:8.12.0
failures=0

endpoint=${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}')}
case "$endpoint" in
unix://*) ;;
*)
  echo "swarm-test.sh: use a local Docker, not $endpoint" >&2
  exit 1
  ;;
esac

cleanup() { docker rm -f "$host" >/dev/null 2>&1 || true; }
trap cleanup EXIT

d() { docker exec "$host" docker "$@"; }
check() {
  if [ "$2" = "$3" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1: want [$3] got [$2]"
    failures=$((failures + 1))
  fi
}
hook() {
  set +e
  out=$(docker exec "$host" sh /root/deploy_service.sh stg "$service" "$1" "$2" "$3" "" "" 2>&1)
  rc=$?
  set -e
  printf '%s\n' "$out" | sed 's/^/     | /'
}
state() { d service inspect "$service" --format '{{.UpdateStatus.State}}'; }

cleanup
docker run -d --privileged --name "$host" docker:29.9.2-dind >/dev/null
for _ in $(seq 1 30); do
  d info >/dev/null 2>&1 && break
  sleep 1
done
d swarm init >/dev/null
d pull -q "$old" >/dev/null
d pull -q "$new" >/dev/null
docker cp "${DEPLOY_SCRIPT:-$here/../deploy_service.sh}" "$host:/root/deploy_service.sh"
old_ref=$(d image inspect "$old" --format '{{index .RepoDigests 0}}')
new_ref=$(d image inspect "$new" --format '{{index .RepoDigests 0}}')

d service create -d --name "$service" --replicas 3 \
  --update-parallelism 1 --update-delay 10s --update-monitor 30s \
  --update-failure-action rollback --update-max-failure-ratio 0.3 --update-order stop-first \
  --rollback-parallelism 1 --rollback-failure-action pause --rollback-monitor 5s \
  --health-cmd 'test "$FCC_API_LOG_LEVEL" != warn' --health-interval 5s --health-timeout 3s \
  --health-start-period 10s --health-retries 2 \
  --env DEPLOYMENT_VERSION=abc1234-20261215-0900 --env FCC_API_LOG_LEVEL=info \
  "$old_ref" sleep 100000 >/dev/null
for _ in $(seq 1 60); do
  [ "$(d service ls --filter "name=$service" --format '{{.Replicas}}')" = "3/3" ] && break
  sleep 2
done

hook "$new_ref" def5678-20261216-1200 debug
check "update through the monitor window exits 0" "$rc" 0
check "update through the monitor window says deployed" "$(printf '%s' "$out" | grep -c "^deployed $new_ref to $service$")" 1
check "update through the monitor window ends completed" "$(state)" completed

hook "$new_ref" def5678-20261216-1200 debug
check "same request exits 0" "$rc" 0
check "same request says already running" "$(printf '%s' "$out" | grep -c "already running")" 1

hook "$old_ref" def5678-20261216-1300 warn
check "unhealthy update exits 1" "$rc" 1
check "unhealthy update names the rollback" "$(printf '%s' "$out" | grep -c 'rollback_completed')" 1
check "unhealthy update leaves the service on the previous image" \
  "$(d service inspect "$service" --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}' | sed 's/.*@//')" "${new_ref##*@}"

if [ "$failures" -ne 0 ]; then
  echo "$failures check(s) failed"
  exit 1
fi
echo "all swarm checks passed"
