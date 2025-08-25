#!/bin/sh
set -e

# Initialize storage directory if empty
# -----------------------------------------------------------
# If the storage directory is empty, copy the initial contents
# and set the correct permissions.
# -----------------------------------------------------------
if [ ! "$(ls -A /var/www/storage)" ]; then
  echo "Initializing storage directory..."
  cp -R /var/www/storage-init/. /var/www/storage
  chown -R www-data:www-data /var/www/storage
fi

# Remove storage-init directory
rm -rf /var/www/storage-init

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

# Run the default command
exec "$@"
