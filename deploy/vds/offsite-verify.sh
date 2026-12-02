#!/usr/bin/env bash
# Проверка offsite-бэкапа: восстановить последний снапшот во временный каталог
# и проверить gzip/дамп. Рабочие файлы и БД не трогает.
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -f .restic.env ]]; then
    echo "offsite: нет .restic.env" >&2
    exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.restic.env
set +a

if [[ -z "${RESTIC_PASSWORD:-}" && -z "${RESTIC_PASSWORD_FILE:-}" ]]; then
    echo "offsite: задайте RESTIC_PASSWORD или RESTIC_PASSWORD_FILE" >&2
    exit 1
fi

target="$(mktemp -d)"
trap 'rm -rf "$target"' EXIT

echo "offsite: restore latest -> $target"
restic restore latest --target "$target"

dump="$(find "$target" -name 'db-*.sql.gz' -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2-)"
if [[ -z "$dump" ]]; then
    echo "offsite: в снапшоте нет db-*.sql.gz" >&2
    exit 1
fi

gzip -t "$dump"
tables="$(zcat "$dump" | grep -c '^CREATE TABLE')"
echo "offsite: dump=$dump tables=$tables"
if [[ "$tables" -lt 10 ]]; then
    echo "offsite: подозрительно мало таблиц ($tables)" >&2
    exit 1
fi

echo "offsite: verify OK"
