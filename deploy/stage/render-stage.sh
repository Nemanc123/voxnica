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

# Пустые значения и заглушки не должны попадать в конфиги: пустой
# STAGE_CERT_NAME даёт путь /live//fullchain.pem, а <...> — битый ключ.
require_value() {
    local key=$1
    local value=${!key:-}

    if [[ -z "$value" ]]; then
        echo "нет $key в .env" >&2
        exit 1
    fi
    if [[ "$value" == change-me* || "$value" == "<"* ]]; then
        echo "$key выглядит как заглушка; задайте реальное значение" >&2
        exit 1
    fi
    case "$key" in
        STAGE_API_DOMAIN|STAGE_RTC_DOMAIN)
            if [[ "$value" == *example.com* ]]; then
                echo "$key выглядит как заглушка (example.com); задайте реальный домен" >&2
                exit 1
            fi
            ;;
    esac
}

for key in \
    STAGE_API_DOMAIN STAGE_RTC_DOMAIN STAGE_CERT_NAME \
    LIVEKIT_API_KEY LIVEKIT_API_SECRET \
    POSTGRES_PASSWORD JWT_SECRET; do
    require_value "$key"
done

mkdir -p runtime
envsubst '${LIVEKIT_API_KEY} ${LIVEKIT_API_SECRET} ${STAGE_RTC_DOMAIN}' \
    < livekit-stage.yaml.template > runtime/livekit-stage.yaml
envsubst '${STAGE_API_DOMAIN} ${STAGE_RTC_DOMAIN} ${STAGE_CERT_NAME}' \
    < nginx-stage.conf.template > runtime/nginx-stage.conf
envsubst '${STAGE_CERT_NAME}' \
    < turn-nginx.conf.template > runtime/turn-nginx.conf
chmod 644 runtime/livekit-stage.yaml runtime/nginx-stage.conf runtime/turn-nginx.conf

echo "stage-конфиги отрендерены в deploy/stage/runtime/"
