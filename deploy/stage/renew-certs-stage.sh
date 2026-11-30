#!/usr/bin/env bash
# Продление stage-сертификата и reload stage nginx/turn.
#
# Добавьте в crontab на VDS (раз в сутки, после production-продления):
#   20 3 * * * /opt/voxnica-stage/renew-certs-stage.sh >> /var/log/dc-stage-certs.log 2>&1
#
# Production-nginx должен быть запущен: он отдаёт ACME-челленджи для
# stage-доменов на 80-м порту. Если production лежит, продление
# повторится на следующий день; старый сертификат продолжает работать.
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

docker compose -f docker-compose.stage.yml --profile certbot run --rm \
    stage_certbot renew --webroot -w /var/www/certbot --quiet

if [ "$(docker inspect -f '{{.State.Running}}' dc_stage_nginx 2>/dev/null || true)" = "true" ]; then
    docker exec dc_stage_nginx nginx -s reload
fi
if [ "$(docker inspect -f '{{.State.Running}}' dc_stage_turn 2>/dev/null || true)" = "true" ]; then
    docker exec dc_stage_turn nginx -s reload
fi

echo "stage-сертификаты проверены, stage nginx/turn перезагружены"
