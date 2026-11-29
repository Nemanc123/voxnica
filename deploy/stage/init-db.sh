#!/usr/bin/env bash
# Применяет схему и миграции к stage-базе.
# Запускать после `docker compose up -d stage_postgres` и до stage_api.
set -euo pipefail

cd "$(dirname "$0")"
set -a
# shellcheck disable=SC1091
. ./.env
set +a

for f in \
    /opt/voxnica/db/001_init.sql \
    /opt/voxnica/db/002_username_hyphen.sql \
    /opt/voxnica/db/003_block_prev.sql \
    /opt/voxnica/db/004_read_states_backfill.sql
do
    echo "applying $(basename "$f")"
    docker exec -i dc_stage_postgres \
        psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" < "$f"
done

echo "stage schema ready"
