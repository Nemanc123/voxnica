#!/usr/bin/env bash
# Рендер конфига stage LiveKit из deploy/stage/.env.
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -f .env ]]; then
    echo "нет .env — создайте его из .env.example" >&2
    exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

mkdir -p runtime
envsubst '${LIVEKIT_API_KEY} ${LIVEKIT_API_SECRET} ${STAGE_RTC_DOMAIN}' \
    < livekit-stage.yaml.template > runtime/livekit-stage.yaml
chmod 644 runtime/livekit-stage.yaml

echo "stage-конфиг отрендерен в deploy/stage/runtime/livekit-stage.yaml"
