#!/usr/bin/env bash
set -euo pipefail
umask 077

# Usage: ./restore-host.sh [snapshot_path_in_bucket]
# Example: ./restore-host.sh daily/backup-2026-11-30_1932.tar.gz.gpg
SNAPSHOT="${1:-latest.tar.gz.gpg}"
BASE_DIR="/root"
R2_REMOTE="r2"
R2_BUCKET="mikrus-backups"
PASS_FILE="/root/.backup-pass"
WORK_DIR="$(mktemp -d /tmp/vps-restore.XXXXXX)"

cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "WARNING: This will overwrite configs, .env files, volumes, and databases in ${BASE_DIR} using${SNAPSHOT}."
read -r -p "Type RESTORE to continue: " CONFIRM
if [[ "$CONFIRM" != "RESTORE" ]]; then
  echo "Aborted."
  exit 1
fi

# 1. Download and decrypt snapshot from Cloudflare R2
echo "[$(date -Iseconds)] Downloading and decrypting${SNAPSHOT}..."
if [[ -f "$PASS_FILE" ]]; then
  rclone cat "${R2_REMOTE}:${R2_BUCKET}/${SNAPSHOT}" \
    | gpg --decrypt --batch --pinentry-mode loopback --passphrase-file "$PASS_FILE" \
    | tar --numeric-owner -xzf - -C "$WORK_DIR"
else
  rclone cat "${R2_REMOTE}:${R2_BUCKET}/${SNAPSHOT}" \
    | gpg --decrypt \
    | tar --numeric-owner -xzf - -C "$WORK_DIR"
fi

# 2. Ensure external reverse proxy network exists
docker network inspect web-proxy >/dev/null 2>&1 || docker network create web-proxy

# 3. Restore stack definitions, Nginx config, scripts, and .env secrets
for stack in billiards-relay cracow360 game-store gymcore nginx-proxy projecthub watchtower; do
  mkdir -p "${BASE_DIR}/${stack}"
  cp -a "${WORK_DIR}/stacks/${stack}/." "${BASE_DIR}/${stack}/"
done

mkdir -p "${BASE_DIR}/scripts"
cp -a "${WORK_DIR}/scripts/." "${BASE_DIR}/scripts/"
chmod 700 "${BASE_DIR}/scripts/"*.sh

for app in cracow360 game-store gymcore projecthub; do
  cp -a "${WORK_DIR}/env/${app}.env" "${BASE_DIR}/${app}/.env"
  chmod 600 "${BASE_DIR}/${app}/.env"
done

# 4. Restore Cracow360 SQLite database and JSON contracts
mkdir -p "${BASE_DIR}/cracow360/data/db" "${BASE_DIR}/cracow360/data/contracts"
cp -a "${WORK_DIR}/cracow360/db/cracow360.db" "${BASE_DIR}/cracow360/data/db/cracow360.db"
cp -a "${WORK_DIR}/cracow360/contracts/." "${BASE_DIR}/cracow360/data/contracts/"

# 5. Restore GameNest uploads Docker volume
docker volume inspect game-store_gamenest_uploads >/dev/null 2>&1 || docker volume create game-store_gamenest_uploads
UPLOADS_MOUNT="$(docker volume inspect -f '{{.Mountpoint}}' game-store_gamenest_uploads)"
rm -rf "${UPLOADS_MOUNT:?}/"*
tar --numeric-owner -xf "${WORK_DIR}/volumes/gamenest_uploads.tar" -C "$UPLOADS_MOUNT"

# 6. Start each Postgres service first, wait for readiness, and import SQL dump
restore_postgres() {
  local stack_dir="$1"
  local service_name="$2"
  local container_name="$3"
  local db_user="$4"
  local db_name="$5"
  local dump_file="$6"

  echo "[$(date -Iseconds)] Starting database${container_name}..."
  (cd "$stack_dir" && docker compose up -d "$service_name")

  until docker exec "$container_name" pg_isready -U "$db_user" -d "$db_name" >/dev/null 2>&1; do
    sleep 2
  done

  echo "[$(date -Iseconds)] Importing ${dump_file} into${db_name}..."
  docker exec -i "$container_name" psql -v ON_ERROR_STOP=1 -U "$db_user" -d "$db_name" < "$dump_file"
}

restore_postgres "${BASE_DIR}/game-store" "db" "game-store-db-1" "gamenest_admin" "gamenest_db" "${WORK_DIR}/db/gamenest.sql"
restore_postgres "${BASE_DIR}/gymcore" "gymcore_db" "gymcore_postgres" "gymcore_admin" "gymcore_db" "${WORK_DIR}/db/gymcore.sql"
restore_postgres "${BASE_DIR}/projecthub" "postgres_db" "projecthub_postgres" "projecthub_admin" "projecthub_db" "${WORK_DIR}/db/projecthub.sql"

# 7. Start all application containers, gateway, and Watchtower
for stack in game-store gymcore projecthub cracow360 billiards-relay nginx-proxy watchtower; do
  echo "[$(date -Iseconds)] Starting stack${stack}..."
  (cd "${BASE_DIR}/${stack}" && docker compose up -d)
done

echo "[$(date -Iseconds)] Full host restore completed successfully."