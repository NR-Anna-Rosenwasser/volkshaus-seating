FROM node:22-alpine AS assets
WORKDIR /build
COPY package.json package-lock.json .npmrc vite.config.js ./
COPY resources ./resources
RUN npm ci && npm run build

FROM serversideup/php:8.4-frankenphp-trixie-v5.2.8 AS app
USER root
# The base already has opcache, pcntl, pdo_pgsql, redis and zip, and listens on port 8080.
RUN install-php-extensions bcmath exif gd intl pgsql
# seating:backup needs pg_dump of the server's major version, which Debian doesn't ship.
RUN apt-get update \
    && apt-get install -y --no-install-recommends postgresql-common \
    && /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh -y \
    && apt-get install -y --no-install-recommends postgresql-client-17 \
    && rm -rf /var/lib/apt/lists/* \
    && install -d -o www-data -g www-data /backups
COPY docker/php.ini "$PHP_INI_DIR/conf.d/zz-app.ini"
ENV APP_BASE_DIR=/app
ENV CADDY_SERVER_ROOT=/app/public
# Laravel resolves the client IP itself. The default lets Caddy rewrite REMOTE_ADDR from Cloudflare headers, which visitors could forge here.
ENV TRUSTED_PROXY=off
# No access log: it would contain visitors' IPs and the personal /s/{token} links.
ENV CADDY_SERVER_EXTRA_DIRECTIVES=log_skip

WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-autoloader --prefer-dist --no-interaction

COPY . .
COPY --from=assets /build/public/build ./public/build
RUN composer dump-autoload --optimize --no-dev --no-scripts --no-interaction \
    && php artisan package:discover \
    && php artisan filament:assets \
    && chmod -R a+rX /app \
    && chown -R www-data:www-data storage bootstrap/cache

USER www-data
ENTRYPOINT ["/app/docker/entrypoint.sh"]
CMD ["frankenphp", "run", "--config", "/etc/frankenphp/Caddyfile", "--adapter", "caddyfile"]
