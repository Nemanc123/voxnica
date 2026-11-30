#!/usr/bin/env bash
# Подставляет секреты из .env в конфиги LiveKit, nginx и SeaweedFS.
# Запускать из deploy/vds перед docker compose up и после смены .env.
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -f .env ]]; then
    echo "нет файла .env — скопируйте .env.example и заполните" >&2
    exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

# Все значения, которые попадают в конфиги, обязательны: пустой
# STAGE_API_DOMAIN даёт "server_name ;" и роняет nginx, а заглушки
# вроде change-me попадают в credentials.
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
        API_DOMAIN|RTC_DOMAIN|S3_DOMAIN|STAGE_API_DOMAIN|STAGE_RTC_DOMAIN)
            if [[ "$value" == *example.com* ]]; then
                echo "$key выглядит как заглушка (example.com); задайте реальный домен" >&2
                exit 1
            fi
            ;;
    esac
}

for key in \
    API_DOMAIN RTC_DOMAIN S3_DOMAIN CERT_NAME \
    STAGE_API_DOMAIN STAGE_RTC_DOMAIN \
    LIVEKIT_API_KEY LIVEKIT_API_SECRET \
    STORAGE_ACCESS_KEY STORAGE_SECRET_KEY \
    STAGE_STORAGE_ACCESS_KEY STAGE_STORAGE_SECRET_KEY \
    POSTGRES_PASSWORD JWT_SECRET; do
    require_value "$key"
done

mkdir -p runtime

envsubst '${LIVEKIT_API_KEY} ${LIVEKIT_API_SECRET} ${RTC_DOMAIN}' \
    < livekit.yaml.template > runtime/livekit.yaml

envsubst '${API_DOMAIN} ${RTC_DOMAIN} ${S3_DOMAIN} ${CERT_NAME} ${STAGE_API_DOMAIN} ${STAGE_RTC_DOMAIN}' \
    < nginx.conf.template > runtime/nginx.conf

envsubst '${STORAGE_ACCESS_KEY} ${STORAGE_SECRET_KEY} ${STAGE_STORAGE_ACCESS_KEY} ${STAGE_STORAGE_SECRET_KEY}' \
    < seaweedfs-s3.json.template > runtime/seaweedfs-s3.json

# Конфиги читают процессы внутри контейнеров под непривилегированными
# пользователями, поэтому 644, а не 600. Секреты всё равно не в Git.
chmod 644 runtime/*.json runtime/*.yaml runtime/*.conf

echo "конфиги отрендерены в deploy/vds/runtime/"
