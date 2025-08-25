# Laravel Docker Production Stack

Production-ready Docker setup for a Laravel application with Nginx (serving built assets), PHP-FPM (optimized multi‑stage build), MySQL 8, and Redis (cache/queues). The stack focuses on immutability, fast cold starts, minimal container permissions, and persistent data segregation via named volumes.

## Contents

1. Overview
2. Architecture & Flow
3. Services
4. Volumes & Persistence
5. Network
6. Environment Variables (.env) Template
7. Quick Start
8. Day‑2 Operations (migrate, tinker, queue, logs, backups)
9. Health Checks
10. Asset Build & Deploy Strategy
11. Extending / Customization
12. Troubleshooting

---

## 1. Overview

This stack builds two custom images:

- `web` (Nginx + pre-built frontend assets) via a multi‑stage build (Node build in Debian → final `nginx:alpine`).
- `php-fpm` (PHP 8.4 FPM) via multi‑stage build (Composer install in builder → lean runtime). A hardened `www-data` user runs the process and an entrypoint performs idempotent migrations + cache warms.

Supporting services:

- `mysql:8.0` for relational data
- `redis:alpine` for cache, sessions, queues, rate limiting

## 2. Architecture & Request Flow

Client → Nginx (`web`) → FastCGI to PHP-FPM (`php-fpm`) → Database / Redis / Storage.

Shared named volumes ensure:

- Persistent DB data (`mysql-data`)
- Persistent framework storage (logs, cache, user uploads) (`storage-data`)
- Built public asset directory (`public-assets`) to guarantee manifest/hash consistency for both Nginx and PHP runtime (e.g., `mix()` / `vite()` helpers)
- Redis data persistence (`redis-data`) if persistence is desired (can be removed if you prefer ephemeral)

## 3. Services

### web (Nginx)

Defined in `compose.yaml` as `web`.

- Builds from `docker/nginx/Dockerfile`.
- Copies only the `public/` directory (immutable artifact) from builder stage.
- Mounts read‑only `storage-data` & `public-assets` volumes (`:ro`) because it only needs to serve files.
- Binds host loopback `127.0.0.1:${NGINX_PORT:-80}->80` (keeps it non-public if behind reverse proxy or local only).

### php-fpm

- Multi‑stage build in `docker/php-fpm/Dockerfile` installing required extensions (MySQL, Postgres, Redis, Intl, Zip, etc.).
- Uses `entrypoint.sh` to:
  1.  Initialize storage if empty (first run) from baked `storage-init` snapshot.
  2.  Retry migrations (wait for DB readiness) with capped retries.
  3.  Cache config & routes for performance.
- Runs as `www-data` (non-root).
- Exposes port `9000` internally (FastCGI only; never published directly).

### mysql

- Official `mysql:8.0` image.
- Health check ensures `php-fpm` waits until database accepts connections.
- Character set/collation set to UTF8MB4.
- Credentials come from `.env` (see template below).

### redis

- Lightweight `redis:alpine`.
- Health check `redis-cli ping`.
- Persists to `redis-data` (remove this volume if ephemeral cache is preferred).

## 4. Volumes & Persistence

| Volume Key      | Actual Name (expanded)              | Purpose                                          | Mounted In             |
| --------------- | ----------------------------------- | ------------------------------------------------ | ---------------------- |
| `mysql-data`    | `${APP_NAME}-mysql-data-production` | MySQL data directory                             | mysql                  |
| `storage-data`  | `${APP_NAME}-storage-production`    | Laravel storage (logs, cache, sessions, uploads) | php-fpm (rw), web (ro) |
| `public-assets` | `${APP_NAME}-public-assets`         | Built production asset bundle (`public/build`)   | php-fpm (rw), web (ro) |
| `redis-data`    | `${APP_NAME}-redis-data-production` | Redis append-only / dump persistence             | redis                  |

To back up critical data, focus primarily on `mysql-data` and any user-generated uploads inside `storage-data/app` or `storage-data/public`.

## 5. Network

A single user-defined network (name: `${APP_NAME}-production`) isolates the stack. Only Nginx publishes a host port. Internal service hostnames match their service keys: `php-fpm`, `mysql`, `redis`.

## 6. Environment Variables (.env) Template

Create a `.env` in the project root (never commit secrets). Minimum set:

```env
APP_NAME=yourapp
APP_ENV=production
APP_KEY=base64:GENERATE_WITH_php_artisan_key_generate
APP_DEBUG=false
APP_URL=https://your-domain.test

NGINX_PORT=8080

DB_CONNECTION=mysql
DB_HOST=mysql
DB_PORT=3306
DB_DATABASE=yourapp
DB_USERNAME=yourapp
DB_PASSWORD=change_me
DB_ROOT_PASSWORD=change_root_pw

CACHE_DRIVER=redis
SESSION_DRIVER=redis
QUEUE_CONNECTION=redis
REDIS_HOST=redis
REDIS_PORT=6379

LOG_CHANNEL=stack
LOG_LEVEL=info
```

Generate `APP_KEY` once the containers are up (see commands below) if you didn’t bake it into the image.

## 7. Quick Start

1. Copy your Laravel application code into this repository root (or ensure this repo already contains it).
2. Create `.env` (see template) – match DB credentials to compose values.
3. (Optional) Pre-build production assets locally if you want to cache dependencies.
4. Start the stack:

```bash
docker compose up -d --build
```

5. Generate application key if empty:

```bash
docker compose exec php-fpm php artisan key:generate --force
```

6. Visit: `http://localhost:${NGINX_PORT:-80}` (defaults to port 80 on loopback).

Images are rebuilt when application code changes impacting Docker layers. For PHP dependencies, update `composer.json` then rebuild.

## 8. Day‑2 Operations

Common tasks (all run inside `php-fpm`):

```bash
# Migrate (entrypoint already does this on boot, but manual runs):
docker compose exec php-fpm php artisan migrate --force

# Queue worker (optional dedicated service; or run ad-hoc):
docker compose exec -d php-fpm php artisan queue:work --tries=3 --sleep=1

# Tinker:
docker compose exec php-fpm php artisan tinker

# Cache clear & rebuild:
docker compose exec php-fpm php artisan optimize:clear
docker compose exec php-fpm php artisan config:cache
docker compose exec php-fpm php artisan route:cache

# Run tests:
docker compose exec php-fpm php artisan test --parallel

# Tail logs (Laravel):
docker compose exec php-fpm tail -f storage/logs/laravel.log

# MySQL shell:
docker compose exec mysql mysql -u"$DB_USERNAME" -p"$DB_PASSWORD" "$DB_DATABASE"

# Redis CLI:
docker compose exec redis redis-cli
```

### Backups

Example MySQL dump:

```bash
docker compose exec mysql mysqldump -uroot -p"$DB_ROOT_PASSWORD" "$DB_DATABASE" > backup_$(date +%F).sql
```

### Updating Images

```bash
docker compose pull
docker compose build --no-cache web php-fpm
docker compose up -d
```

## 9. Health Checks

Service health checks (compose):

- `mysql`: `mysqladmin ping`
- `redis`: `redis-cli ping`
- `php-fpm`: custom script `php-fpm-healthcheck` (ensures FPM pool responds)

You can add an Nginx /status endpoint or rely on upstream monitoring hitting application routes. The PHP-FPM pool has `pm.status_path = /status` enabled internally (exposed through FastCGI if you configure an Nginx location block — currently not added to `nginx.conf` to avoid leaking info). Add carefully behind auth if needed.

## 10. Asset Build & Deploy Strategy

Assets are built in the `web` image builder stage (Node + npm). Build output in `public/build` is:

- Copied into the Nginx image (immutable artifact)
- Also shared via `public-assets` volume to `php-fpm` so runtime helper functions (e.g. `Vite::asset()` or `mix()`) reference the same hashed manifest.

If you change frontend dependencies or `package.json`, rebuild the `web` image:

```bash
docker compose build web --no-cache
docker compose up -d
```

## 11. Extending / Customization

Ideas:

- Add a `queue-worker` service dedicated to queue processing instead of ad-hoc commands.
- Add `scheduler` service running `php artisan schedule:work` (or cron container) for scheduled tasks.
- Add separate staging stack by duplicating compose file with different network/volume suffixes.
- Swap MySQL for Postgres (extensions already included: `pdo_pgsql`, `pgsql`).
- Introduce centralized log shipping (e.g., sidecar Fluent Bit mounting `storage-data`).
- Implement multi-arch builds via `docker buildx bake` for ARM/AMD compatibility.

## 12. Troubleshooting

| Issue                          | Diagnosis                                  | Fix                                                              |
| ------------------------------ | ------------------------------------------ | ---------------------------------------------------------------- |
| App 500 errors on first boot   | DB not ready during first migrations       | Entrypoint retries; check `docker compose logs php-fpm`          |
| Assets 404                     | `public-assets` not mounted / build failed | Rebuild `web` image; ensure `npm run build` succeeded            |
| Permission errors in storage   | Volume owned by root on host               | `docker compose exec php-fpm chown -R www-data:www-data storage` |
| Missing APP_KEY                | Forgot to generate key                     | Run `php artisan key:generate --force`                           |
| Slow responses                 | Config/route caches missing                | Run cache commands in Section 8                                  |
| Cannot connect to DB from host | Port not published intentionally           | Temporarily uncomment/ add MySQL port mapping in compose file    |

### Inspect Container

```bash
docker compose ps
docker compose logs -f --tail=150 php-fpm
docker compose exec php-fpm php --version
```

### Recreate Without Cache

```bash
docker compose down
docker compose build --no-cache
docker compose up -d
```

## Security Notes

- Nginx bound to loopback only: expose via reverse proxy / load balancer when deploying to production host.
- Keep `.env` out of version control (.gitignore).
- Consider enabling TLS termination at an upstream proxy (Traefik, Caddy, ingress controller, etc.).
- Review `nginx.conf` before exposing publicly (add security headers, rate limiting, gzip / brotli as required).