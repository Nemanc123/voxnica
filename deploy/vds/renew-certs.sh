#!/usr/bin/env bash
# Продление production-сертификата и перезагрузка nginx.
# Stage-сертификат живёт в отдельном томе voxnica_stage_certs и
# продлевается своим cron: deploy/stage/renew-certs-stage.sh.
# Добавьте в crontab на VDS (раз в сутки):
#   45 3 * * * /opt/voxnica/deploy/vds/renew-certs.sh >> /var/log/voxnica-certs.log 2>&1
set -euo pipefail

cd "$(dirname "$0")"

set -a
# shellcheck disable=SC1091
. ./.env
set +a

docker compose --profile certbot run --rm \
    certbot renew --cert-name "$CERT_NAME" \
    --webroot -w /var/www/certbot --quiet

docker compose exec -T nginx nginx -s reload
echo "production-сертификат проверен, nginx перезагружен"
