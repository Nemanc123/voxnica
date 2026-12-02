#!/usr/bin/env bash
# Первичная инициализация offsite-репозитория restic.
# Запускать один раз после создания bucket и .restic.env.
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

restic init
restic snapshots
