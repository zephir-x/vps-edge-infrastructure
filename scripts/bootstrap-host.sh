#!/usr/bin/env bash
set -euo pipefail

# Host OS bootstrap for bare-metal Disaster Recovery on Ubuntu 26.04 LTS (x86_64)
if [[ "$EUID" -ne 0 ]]; then
  echo "Run this script as root."
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "[1/6] Installing base packages (gnupg, sqlite3, curl, cron)..."
apt-get update
apt-get install -y ca-certificates curl gnupg sqlite3 cron logrotate

echo "[2/6] Verifying Docker Engine and Compose plugin..."
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
fi

echo "[3/6] Installing latest rclone (.deb) to avoid outdated apt S3/R2 501 issues..."
curl -fsSL -o /tmp/rclone.deb https://downloads.rclone.org/rclone-current-linux-amd64.deb
dpkg -i /tmp/rclone.deb
rm -f /tmp/rclone.deb

echo "[4/6] Configuring logrotate for backup logs..."
cat <<'EOF' > /etc/logrotate.d/vps-backup
/var/log/vps-backup.log {
    su root root
    monthly
    rotate 3
    compress
    missingok
    notifempty
    create 640 root root
}
EOF

echo "[5/6] Registering daily encrypted backup cron job (04:30 UTC)..."
systemctl enable --now cron
{ crontab -l 2>/dev/null | grep -v '/root/scripts/backup-state.sh' || true; echo "30 4 * * * /root/scripts/backup-state.sh >> /var/log/vps-backup.log 2>&1"; } | crontab -

echo "[6/6] Applying host firewall baseline..."
if [[ -x "${SCRIPT_DIR}/firewall-hardening.sh" ]]; then
  "${SCRIPT_DIR}/firewall-hardening.sh"
else
  echo "Notice: ${SCRIPT_DIR}/firewall-hardening.sh not found or not executable. Run it manually."
fi

cat <<'EOF'

Bootstrap completed. Next steps to restore production state:
  1. Create /root/.config/rclone/rclone.conf (chmod 600) with your Cloudflare R2 token.
  2. Save your AES-256 passphrase to /root/.backup-pass (chmod 600).
  3. Run: ./scripts/restore-host.sh
EOF