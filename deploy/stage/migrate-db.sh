#!/usr/bin/env bash
# Применяет указанные SQL-миграции к существующей stage-базе.
# init-db.sh — только для пустой базы; этот скрипт — для обновлений.
#
# Пример:
#   ./migrate-db.sh /opt/voxnica-stage/db/005_new_column.sql
set -euo pipefail

cd "$(dirname "$0")"

if [[ $# -eq 0 ]]; then
    echo "usage: $0 <migration.sql> [...]" >&2
    exit 1
fi
if [[ ! -f .env ]]; then
    echo "нет .env — создайте его из .env.example" >&2
    exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

for f in "$@"; do
    if [[ ! -f "$f" ]]; then
        echo "нет файла $f" >&2
        exit 1
    fi
    echo "applying $(basename "$f")"
    docker exec -i dc_stage_postgres \
        psql -1 -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" < "$f"
done

echo "stage migrations applied"
