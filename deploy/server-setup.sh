#!/usr/bin/env bash
set -euo pipefail

# One-time provisioning script for Ubuntu LTS (24.04 / 26.04) EC2 instance.
# Run as root or with sudo: sudo bash server-setup.sh yourdomain.com

DOMAIN="${1:-_}"
APP_DIR="/var/www/bitspark"
DEPLOY_USER="${SUDO_USER:-ubuntu}"

echo "==> Adding 1GB swapfile if none exists (prevents OOM on t3.micro)..."
if [ ! -f /swapfile ] && [ "$(swapon --show | wc -l)" -eq 0 ]; then
  fallocate -l 1G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

echo "==> Updating apt and installing Nginx, PHP, Composer, Supervisor..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y software-properties-common curl unzip git nginx supervisor

# Use ondrej/php for PHP 8.2 if available on this Ubuntu release; otherwise use native Ubuntu PHP
if add-apt-repository -y ppa:ondrej/php && apt-get update -y && apt-cache show php8.2-fpm >/dev/null 2>&1; then
  PHP_PREFIX="php8.2"
else
  PHP_PREFIX="php"
fi

apt-get install -y \
  "${PHP_PREFIX}-fpm" "${PHP_PREFIX}-cli" "${PHP_PREFIX}-common" \
  "${PHP_PREFIX}-mysql" "${PHP_PREFIX}-pgsql" "${PHP_PREFIX}-sqlite3" \
  "${PHP_PREFIX}-xml" "${PHP_PREFIX}-mbstring" "${PHP_PREFIX}-curl" \
  "${PHP_PREFIX}-zip" "${PHP_PREFIX}-bcmath" "${PHP_PREFIX}-intl" "${PHP_PREFIX}-gd"

PHP_VER="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
echo "==> Installed PHP $PHP_VER"

if ! command -v composer >/dev/null 2>&1; then
  curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer
fi

echo "==> Creating zero-downtime directory structure..."
mkdir -p "$APP_DIR/releases"
mkdir -p "$APP_DIR/shared/storage/app/public"
mkdir -p "$APP_DIR/shared/storage/framework/cache/data"
mkdir -p "$APP_DIR/shared/storage/framework/sessions"
mkdir -p "$APP_DIR/shared/storage/framework/views"
mkdir -p "$APP_DIR/shared/storage/logs"

chown -R "$DEPLOY_USER:www-data" "$APP_DIR"
chmod -R 775 "$APP_DIR/shared/storage"

echo "==> Configuring passwordless sudo for PHP-FPM reload and Supervisor..."
cat <<EOF >/etc/sudoers.d/bitspark-deploy
$DEPLOY_USER ALL=(ALL) NOPASSWD: /bin/systemctl reload php${PHP_VER}-fpm, /usr/bin/supervisorctl
EOF
chmod 440 /etc/sudoers.d/bitspark-deploy
visudo -cf /etc/sudoers.d/bitspark-deploy

echo "==> Installing Nginx configuration..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sed "s/__DOMAIN__/$DOMAIN/g" "$SCRIPT_DIR/nginx.conf" >/etc/nginx/sites-available/bitspark
ln -sfn /etc/nginx/sites-available/bitspark /etc/nginx/sites-enabled/bitspark
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable --now nginx "php${PHP_VER}-fpm"
systemctl reload nginx

echo "==> Installing Supervisor worker configuration..."
systemctl enable --now supervisor
cp "$SCRIPT_DIR/supervisor-worker.conf" /etc/supervisor/conf.d/bitspark-worker.conf
supervisorctl reread
supervisorctl update

echo "==> Adding Laravel scheduler cron job..."
CRON_LINE="* * * * * $DEPLOY_USER php $APP_DIR/current/artisan schedule:run >> /dev/null 2>&1"
echo "$CRON_LINE" >/etc/cron.d/bitspark-scheduler
chmod 644 /etc/cron.d/bitspark-scheduler

echo "==> Server setup complete!"
echo "Next: Create $APP_DIR/shared/.env with your production credentials (APP_KEY, DB_*, etc.)."
