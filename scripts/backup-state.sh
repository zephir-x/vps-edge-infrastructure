#!/usr/bin/env bash
set -euo pipefail
umask 077

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Prevent overlapping runs if a previous backup stalls
exec 9>/var/lock/vps-backup.lock
if ! flock -n 9; then
  echo "[$(date -Iseconds)] Another backup is already running. Skipping."
  exit 0
fi

# Production host uses flat stack directories under /root/<stack>
BASE_DIR="/root"
R2_REMOTE="r2"
R2_BUCKET="mikrus-backups"
PASS_FILE="/root/.backup-pass"
TIMESTAMP="$(date +%Y-%m-%d_%H%M)"
WORK_DIR="$(mktemp -d /var/tmp/vps-backup.XXXXXX)"
ARCHIVE_FILE="/var/tmp/backup-${TIMESTAMP}.tar.gz.gpg"

cleanup() {
  rm -rf "$WORK_DIR" "$ARCHIVE_FILE"
}
trap cleanup EXIT

mkdir -p "$WORK_DIR/db" "$WORK_DIR/cracow360/db" "$WORK_DIR/volumes" "$WORK_DIR/env" "$WORK_DIR/stacks" "$WORK_DIR/scripts"

echo "[$(date -Iseconds)] Starting full VPS state backup..."

# 1. Logical PostgreSQL dumps (consistent online snapshots)
docker exec game-store-db-1 pg_dump -U gamenest_admin -d gamenest_db --clean --if-exists > "$WORK_DIR/db/gamenest.sql"
docker exec gymcore_postgres pg_dump -U gymcore_admin -d gymcore_db --clean --if-exists > "$WORK_DIR/db/gymcore.sql"
docker exec projecthub_postgres pg_dump -U projecthub_admin -d projecthub_db --clean --if-exists > "$WORK_DIR/db/projecthub.sql"

# 2. Transactional SQLite snapshot and JSON contracts for Cracow360
sqlite3 "${BASE_DIR}/cracow360/data/db/cracow360.db" ".timeout 5000" ".backup '${WORK_DIR}/cracow360/db/cracow360.db'"
cp -a "${BASE_DIR}/cracow360/data/contracts" "$WORK_DIR/cracow360/contracts"

# 3. GameNest user uploads volume archived with numeric UID/GID ownership
UPLOADS_MOUNT="$(docker volume inspect -f '{{.Mountpoint}}' game-store_gamenest_uploads)"
tar --numeric-owner -cf "$WORK_DIR/volumes/gamenest_uploads.tar" -C "$UPLOADS_MOUNT" .

# 4. Application environment secrets
for app in cracow360 game-store gymcore projecthub; do
  cp -a "${BASE_DIR}/${app}/.env" "$WORK_DIR/env/${app}.env"
done

# 5. All Docker Compose stacks, Nginx reverse proxy config, and maintenance scripts
for stack in billiards-relay cracow360 game-store gymcore nginx-proxy projecthub watchtower; do
  mkdir -p "$WORK_DIR/stacks/${stack}"
  cp -a "${BASE_DIR}/${stack}/docker-compose.yml" "$WORK_DIR/stacks/${stack}/docker-compose.yml"
done
cp -a "${BASE_DIR}/nginx-proxy/nginx.conf" "$WORK_DIR/stacks/nginx-proxy/nginx.conf"
cp -a "${BASE_DIR}/scripts/." "$WORK_DIR/scripts/"

# 6. Stream archive directly into AES-256 GPG encryption
tar --numeric-owner -czf - -C "$WORK_DIR" . \
  | gpg --symmetric --cipher-algo AES256 --batch --yes --pinentry-mode loopback \
    --passphrase-file "$PASS_FILE" -o "$ARCHIVE_FILE"

ARCHIVE_SIZE="$(du -h "$ARCHIVE_FILE" | cut -f1)"
echo "[$(date -Iseconds)] Encrypted archive created (${ARCHIVE_SIZE}). Uploading to R2..."

# 7. Multipart upload with hard timeout + instant server-side copy for latest pointer
RCLONE_OPTS=(
  --s3-upload-cutoff 16M
  --s3-chunk-size 16M
  --contimeout 30s
  --timeout 2m
  --retries 2
  --low-level-retries 3
)

timeout 20m rclone copyto "${RCLONE_OPTS[@]}" \
  "$ARCHIVE_FILE" "${R2_REMOTE}:${R2_BUCKET}/daily/backup-${TIMESTAMP}.tar.gz.gpg"

timeout 5m rclone copyto --contimeout 30s --timeout 2m --retries 2 \
  "${R2_REMOTE}:${R2_BUCKET}/daily/backup-${TIMESTAMP}.tar.gz.gpg" \
  "${R2_REMOTE}:${R2_BUCKET}/latest.tar.gz.gpg"

echo "[$(date -Iseconds)] Backup completed successfully."