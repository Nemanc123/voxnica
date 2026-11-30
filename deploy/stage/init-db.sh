#!/usr/bin/env bash
# Применяет схему и миграции к stage-базе.
# Запускать после `docker compose up -d stage_postgres` и до stage_api.
#
# DB_DIR — каталог с SQL-файлами релиза, который проверяем. По умолчанию
# /opt/voxnica-stage/db: stage не должен зависеть от production-checkout.
set -euo pipefail

cd "$(dirname "$0")"
set -a
# shellcheck disable=SC1091
. ./.env
set +a

db_dir="${DB_DIR:-/opt/voxnica-stage/db}"
if [[ ! -d "$db_dir" ]]; then
    echo "нет каталога $db_dir — скопируйте db/ из проверяемого релиза" >&2
    exit 1
fi

# init-db — только для пустой stage-базы. Повторный запуск на рабочей
# базе упадёт на CREATE TABLE; лучше остановиться сразу и понятно.
if ! initialized=$(docker exec -i dc_stage_postgres \
    psql -tAc "SELECT to_regclass('public.users') IS NOT NULL" \
        -U "$POSTGRES_USER" -d "$POSTGRES_DB"); then
    echo "не удалось подключиться к dc_stage_postgres — проверьте, что контейнер запущен" >&2
    exit 1
fi

if [[ "$initialized" == "t" ]]; then
    echo "stage DB already initialized; init-db is only for a fresh database" >&2
    exit 1
fi

for f in "$db_dir"/*.sql; do
    if [[ ! -f "$f" ]]; then
        echo "в $db_dir нет SQL-файлов" >&2
        exit 1
    fi
    base=$(basename "$f")
    # Демо-данные не должны попадать в stage: это не миграция.
    if [[ "$base" == *seed* ]]; then
        echo "skip demo seed $base"
        continue
    fi
    echo "applying $base"
    docker exec -i dc_stage_postgres \
        psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" < "$f"
done

echo "stage schema ready"
