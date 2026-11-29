#!/usr/bin/env bash
# Рендер конфигов stage: LiveKit, nginx и TURN из .env.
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
envsubst '${STAGE_API_DOMAIN} ${STAGE_RTC_DOMAIN} ${STAGE_CERT_NAME}' \
    < nginx-stage.conf.template > runtime/nginx-stage.conf
envsubst '${STAGE_CERT_NAME}' \
    < turn-nginx.conf.template > runtime/turn-nginx.conf
chmod 644 runtime/livekit-stage.yaml runtime/nginx-stage.conf runtime/turn-nginx.conf

echo "stage-конфиги отрендерены в deploy/stage/runtime/"
