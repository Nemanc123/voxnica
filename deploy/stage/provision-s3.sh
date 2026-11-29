#!/usr/bin/env bash
# Создаёт/обновляет S3-пользователя stage и записывает его ключи в .env.
# Запускать на VDS из /opt/voxnica-stage, когда dc_vds_storage работает.
#
# Секреты не печатаются: provision/export идут во временные root-only
# файлы, которые удаляются на выходе. Нужен python3 на хосте.
set -euo pipefail

cd "$(dirname "$0")"

if [[ ! -f .env ]]; then
    echo "нет .env — создайте его из .env.example" >&2
    exit 1
fi
if ! docker inspect dc_vds_storage >/dev/null 2>&1; then
    echo "dc_vds_storage не найден — сначала поднимите production storage" >&2
    exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
    echo "нужен python3 на VDS для разбора IAM export" >&2
    exit 1
fi

tmpdir=$(mktemp -d /root/voxnica-stage-s3.XXXXXX)
chmod 700 "$tmpdir"
cleanup() {
    docker exec dc_vds_storage rm -f /tmp/stage-iam.json >/dev/null 2>&1 || true
    rm -rf "$tmpdir"
}
trap cleanup EXIT

# Идемпотентно: если stage уже есть, команда обновит политику и не создаст
# второй ключ. Вывод содержит секрет, поэтому только в root-only файл.
printf 's3.user.provision -name stage -bucket voxnica-stage -role readwrite\n' |
    docker exec -i dc_vds_storage weed shell -master=localhost:9333 \
        >"$tmpdir/provision.log" 2>&1

printf 's3.iam.export -file /tmp/stage-iam.json\n' |
    docker exec -i dc_vds_storage weed shell -master=localhost:9333 \
        >"$tmpdir/export.log" 2>&1

if ! docker exec dc_vds_storage test -s /tmp/stage-iam.json; then
    echo "s3.iam.export не создал /tmp/stage-iam.json" >&2
    exit 1
fi

docker cp dc_vds_storage:/tmp/stage-iam.json "$tmpdir/iam.json" >/dev/null
chmod 600 "$tmpdir/iam.json"

python3 - "$tmpdir/iam.json" .env /opt/voxnica/deploy/vds/.env <<'PY'
import json
import os
import sys
import tempfile

iam_path, env_path, prod_env = sys.argv[1], sys.argv[2], sys.argv[3]
with open(iam_path, encoding='utf-8') as f:
    data = json.load(f)

stage = next((u for u in data.get('identities', []) if u.get('name') == 'stage'), None)
if stage is None:
    raise SystemExit('в IAM export нет identity stage')
credentials = stage.get('credentials') or []
if not credentials:
    raise SystemExit('у identity stage нет credentials')
access = credentials[0].get('accessKey')
secret = credentials[0].get('secretKey')
if not access or not secret:
    raise SystemExit('пустые accessKey/secretKey у stage')


def update_env(path, access_key, secret_key):
    with open(path, encoding='utf-8') as f:
        lines = f.readlines()

    seen_access = seen_secret = False
    new_lines = []
    for line in lines:
        if line.startswith(access_key + '='):
            new_lines.append(access_key + '=' + access + '\n')
            seen_access = True
        elif line.startswith(secret_key + '='):
            new_lines.append(secret_key + '=' + secret + '\n')
            seen_secret = True
        else:
            new_lines.append(line)
    if not seen_access:
        new_lines.append(access_key + '=' + access + '\n')
    if not seen_secret:
        new_lines.append(secret_key + '=' + secret + '\n')

    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix='.env.')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        f.writelines(new_lines)
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


update_env(env_path, 'STORAGE_ACCESS_KEY', 'STORAGE_SECRET_KEY')
print('stage_s3_env_updated=1')

if os.path.exists(prod_env):
    update_env(prod_env, 'STAGE_STORAGE_ACCESS_KEY', 'STAGE_STORAGE_SECRET_KEY')
    print('prod_s3_env_updated=1')
else:
    print('prod_env_missing=1')
PY

echo "stage S3 user ready; policy=voxnica-stage-stage-readwrite"
