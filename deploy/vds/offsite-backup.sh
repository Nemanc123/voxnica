#!/usr/bin/env bash
# Offsite-бэкап локальных дампов в S3-совместимое хранилище через restic.
#
# Запускается после backup.sh (cron 03:30). Локальные файлы не удаляет.
# Секреты — в .restic.env (права 600, в Git не попадает).
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -f .restic.env ]]; then
    echo "offsite: нет .restic.env — скопируйте .restic.env.example и заполните" >&2
    exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.restic.env
set +a

: "${RESTIC_REPOSITORY:?RESTIC_REPOSITORY не задан}"
: "${AWS_ACCESS_KEY_ID:?AWS_ACCESS_KEY_ID не задан}"
: "${AWS_SECRET_ACCESS_KEY:?AWS_SECRET_ACCESS_KEY не задан}"
if [[ -z "${RESTIC_PASSWORD:-}" && -z "${RESTIC_PASSWORD_FILE:-}" ]]; then
    echo "offsite: задайте RESTIC_PASSWORD или RESTIC_PASSWORD_FILE" >&2
    exit 1
fi

if ! command -v restic >/dev/null 2>&1; then
    echo "offsite: restic не установлен (apt-get install restic)" >&2
    exit 1
fi

if [[ ! -d backups ]]; then
    echo "offsite: нет каталога backups — сначала backup.sh" >&2
    exit 1
fi

echo "offsite: backup $(date -Is)"
restic backup "$PWD/backups" \
    --tag voxnica \
    --host "$(hostname -s)"

echo "offsite: retention"
restic forget \
    --tag voxnica \
    --keep-daily 7 \
    --keep-weekly 4 \
    --keep-monthly 6 \
    --prune

echo "offsite: check"
restic check

echo "offsite: готово $(date -Is)"
