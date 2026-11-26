#!/usr/bin/env bash
set -euo pipefail

RELEASE_SHA="${1:?Usage: remote-deploy.sh <release-sha>}"
APP_DIR="/var/www/bitspark"
SHARED_DIR="$APP_DIR/shared"
RELEASE_DIR="$APP_DIR/releases/$RELEASE_SHA"
CURRENT_LINK="$APP_DIR/current"
KEEP_RELEASES=5
PHP_VER="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"

if [ ! -d "$RELEASE_DIR" ]; then
  echo "Release directory does not exist: $RELEASE_DIR" >&2
  exit 1
fi

if [ ! -f "$SHARED_DIR/.env" ]; then
  echo "Missing shared .env at $SHARED_DIR/.env" >&2
  exit 1
fi

echo "==> Linking shared .env and storage..."
ln -sfn "$SHARED_DIR/.env" "$RELEASE_DIR/.env"
rm -rf "$RELEASE_DIR/storage"
ln -sfn "$SHARED_DIR/storage" "$RELEASE_DIR/storage"

cd "$RELEASE_DIR"

echo "==> Installing production Composer dependencies..."
composer install --no-dev --optimize-autoloader --no-interaction --prefer-dist

echo "==> Ensuring storage symlink and permissions..."
php artisan storage:link || true
chgrp -R www-data "$RELEASE_DIR/bootstrap/cache"
chmod -R ug+rwx "$RELEASE_DIR/bootstrap/cache"

echo "==> Running database migrations..."
php artisan migrate --force

echo "==> Optimizing Laravel caches..."
php artisan optimize

echo "==> Atomically switching current release symlink..."
ln -sfn "$RELEASE_DIR" "${CURRENT_LINK}.tmp"
mv -Tf "${CURRENT_LINK}.tmp" "$CURRENT_LINK"

echo "==> Reloading PHP-FPM ($PHP_VER) and restarting queue workers..."
sudo systemctl reload "php${PHP_VER}-fpm"
php "$CURRENT_LINK/artisan" queue:restart || true
sudo supervisorctl restart bitspark-worker:* || true

echo "==> Cleaning up old releases (keeping last $KEEP_RELEASES)..."
cd "$APP_DIR/releases"
(ls -1dt */ 2>/dev/null || true) | tail -n +"$((KEEP_RELEASES + 1))" | xargs -r rm -rf

echo "==> Deployment $RELEASE_SHA complete!"
