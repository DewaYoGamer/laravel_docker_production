#!/bin/sh
set -e

# Initialize storage directory if empty
if [ ! "$(ls -A /var/www/storage)" ]; then
  echo "Initializing storage directory..."
  cp -R /var/www/storage-init/. /var/www/storage
fi

# Initialize public build assets when using a fresh volume
if [ -d /var/www/public-build-init ]; then
  if [ ! -d /var/www/public/build ] || [ ! "$(ls -A /var/www/public/build)" ]; then
    echo "Seeding public build assets..."
    mkdir -p /var/www/public/build
    cp -R /var/www/public-build-init/. /var/www/public/build
  fi
fi

# Remove initialization directories
rm -rf /var/www/storage-init /var/www/public-build-init

# Run Laravel migrations
# -----------------------------------------------------------
# Ensure the database schema is up to date.
# -----------------------------------------------------------
# Try running migrations several times (useful if DB isn't ready yet)
max_retries=10
retry_interval=5
count=0

until php artisan migrate --force; do
    count=$((count+1))
    if [ "$count" -ge "$max_retries" ]; then
        echo "ERROR: Migrations failed after $count attempts."
        exit 1
    fi
    echo "php artisan migrate failed. Retrying in ${retry_interval}s... (attempt ${count}/${max_retries})"
    sleep "$retry_interval"
done

# Clear and cache configurations
# -----------------------------------------------------------
# Improves performance by caching config and routes.
# -----------------------------------------------------------
php artisan config:cache
php artisan route:cache

# Ensure runtime directories are owned by www-data
chown -R www-data:www-data /var/www/storage /var/www/bootstrap/cache

# Start PHP-FPM in the background
php-fpm --daemonize

# Run the default command
exec "$@"
