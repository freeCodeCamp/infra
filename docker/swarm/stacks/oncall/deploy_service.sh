#!/bin/sh
set -u

env_name=${1:-}
service=${2:-}
image=${3:-}
version=${4:-}
log_level=${5:-}
release=${6:-}
release_sha256=${7:-}

deadline=${DEPLOY_DEADLINE:-1500}
case "$deadline" in '' | *[!0-9]*) deadline=1500 ;; esac
poll=${DEPLOY_POLL:-2}
case "$poll" in '' | *[!0-9]*) poll=2 ;; esac

nl='
'

refuse() {
  echo "refused: $*"
  exit 1
}

matches() {
  case "$1" in *"$nl"*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eqx -e "$2"
}

field() {
  docker service inspect --format "$1" "$service"
}

case "$env_name" in
stg | prd) ;;
*) refuse "the environment must be stg or prd" ;;
esac

if matches "$service" "$env_name-api_svc-api-(alpha|bravo)"; then
  app=api
elif matches "$service" "$env_name-client-[a-z]{3}_web"; then
  app=client
else
  refuse "$service is not a $env_name api or client service"
fi

matches "$image" '[a-z0-9.-]+(/[a-z0-9._-]+)+@sha256:[0-9a-f]{64}' ||
  refuse "the image must be <repository>@sha256:<digest>"
matches "$version" '[0-9a-f]{7,40}-[0-9]{8}-[0-9]{4}' ||
  refuse "the version must be a build tag such as abc1234-20261216-1200"

set -- --env-add "DEPLOYMENT_VERSION=$version"
if [ "$app" = api ]; then
  matches "$log_level" 'debug|info|warn' || refuse "the log level must be debug, info or warn"
  [ -z "$release$release_sha256" ] || refuse "a release is for a client service"
  set -- "$@" --env-add "FCC_API_LOG_LEVEL=$log_level"
else
  [ -z "$log_level" ] || refuse "a log level is for an api service"
  matches "$release" "$env_name-release-[0-9]+-[0-9]+" ||
    refuse "the release must be $env_name-release-<run>-<attempt>"
  matches "$release_sha256" '[0-9a-f]{64}' || refuse "the release sha256 must be 64 lowercase hex"
  set -- "$@" --env-add "CLIENT_RELEASE=$release" --env-add "CLIENT_RELEASE_SHA256=$release_sha256"
fi

if ! current=$(field '{{.Spec.TaskTemplate.ContainerSpec.Image}}' 2>&1); then
  if printf '%s\n' "$current" | grep -qi 'no such service'; then
    echo "service $service not found; run the stack deploy runbook"
  else
    printf '%s\n' "$current"
  fi
  exit 1
fi

running=${current%@*}
case "${running##*/}" in *:*) running=${running%:*} ;; esac
repo=${image%@*}
[ "$running" = "$repo" ] || refuse "$repo is not the repository that $service runs ($running)"

same=yes
[ "${current##*@}" = "${image##*@}" ] || same=no
if [ "$same" = yes ]; then
  env_now=$(field '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}') || exit 1
  for pair in "$@"; do
    [ "$pair" = --env-add ] && continue
    printf '%s\n' "$env_now" | grep -Fxq -e "$pair" || same=no
  done
fi

state() {
  field '{{if .UpdateStatus}}{{.UpdateStatus.State}}{{end}}'
}

message() {
  field '{{if .UpdateStatus}}{{.UpdateStatus.Message}}{{end}}'
}

if [ "$same" = yes ]; then
  now=$(state) || exit 1
  case "$now" in
  '' | completed)
    echo "$service already running $image"
    exit 0
    ;;
  updating | rollback_started)
    echo "a rollout of this request still runs ($now); read docker service inspect $service"
    exit 2
    ;;
  *)
    echo "$service is in update state $now: $(message)"
    exit 1
    ;;
  esac
fi

echo "updating $service to $image, version $version"
start=$(date +%s)
timeout "$deadline" docker service update --detach=false --quiet --with-registry-auth \
  --image "$image" "$@" "$service" >/dev/null
rc=$?
case "$rc" in
0) ;;
124 | 143)
  echo "result unknown after $deadline s; read docker service inspect $service"
  exit 2
  ;;
*)
  echo "docker service update exited $rc"
  exit 1
  ;;
esac

now=$(state) || exit 1
while [ "$now" = updating ] && [ $(($(date +%s) - start)) -lt "$deadline" ]; do
  sleep "$poll"
  now=$(state) || exit 1
done
if [ "$now" = updating ]; then
  echo "result unknown after $deadline s; read docker service inspect $service"
  exit 2
fi
after=$(field '{{.Spec.TaskTemplate.ContainerSpec.Image}}') || exit 1
if [ "$now" = completed ] && [ "${after##*@}" = "${image##*@}" ]; then
  echo "deployed $image to $service"
  exit 0
fi
echo "update of $service ended in state ${now:-none}: $(message)"
exit 1
