#!/usr/bin/env bash
# Первый выпуск stage-сертификата в отдельный том voxnica_stage_certs.
#
# HTTP-01 обслуживает production nginx на 80-м порту: stage-домены уже
# прописаны в его конфиге для ACME. Stage-certbot пишет челлендж в общий
# webroot — это публичные файлы проверки, не секреты. Private key stage
# остаётся только в voxnica_stage_certs и не попадает в production-том.
#
# Запускать на VDS из /opt/voxnica-stage, когда production nginx работает.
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

for key in STAGE_API_DOMAIN STAGE_RTC_DOMAIN STAGE_CERT_NAME LETSENCRYPT_EMAIL; do
    if [[ -z "${!key:-}" ]]; then
        echo "нет $key в .env" >&2
        exit 1
    fi
    if [[ "${!key}" == change-me* || "${!key}" == "<"* ]]; then
        echo "$key выглядит как заглушка; задайте реальное значение" >&2
        exit 1
    fi
done

docker compose -f docker-compose.stage.yml --profile certbot run --rm \
    stage_certbot certonly --webroot -w /var/www/certbot \
    --cert-name "$STAGE_CERT_NAME" \
    -d "$STAGE_API_DOMAIN" -d "$STAGE_RTC_DOMAIN" \
    --agree-tos -m "$LETSENCRYPT_EMAIL" --non-interactive \
    --keep-until-expiring --expand

echo "stage-сертификат $STAGE_CERT_NAME выпущен в voxnica_stage_certs"
