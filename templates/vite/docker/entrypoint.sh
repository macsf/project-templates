#!/bin/sh
# Drop to HOST_UID:HOST_GID when running as root, apply migrations unless
# RUN_MIGRATIONS=false (a separate compose `migrate` service may do it once), and exec the CMD.
set -eu

if [ "$(id -u)" = "0" ]; then
  TARGET_UID="${HOST_UID:-0}"
  TARGET_GID="${HOST_GID:-0}"
  mkdir -p /home/app

  case "$TARGET_UID" in
    ""|*[!0-9]*) TARGET_UID=0 ;;
  esac
  case "$TARGET_GID" in
    ""|*[!0-9]*) TARGET_GID=0 ;;
  esac

  if [ "$TARGET_UID" != "0" ]; then
    groupmod -o -g "$TARGET_GID" node 2>/dev/null || true
    usermod -o -u "$TARGET_UID" -g "$TARGET_GID" node 2>/dev/null || true
    export HOME=/home/app
    exec gosu node "$0" "$@"
  fi
fi

# @if prisma
if [ "${RUN_MIGRATIONS:-true}" = "true" ] && [ -d prisma ]; then
  echo "Applying Prisma migrations..."
  ./node_modules/.bin/prisma migrate deploy
fi
# @endif
# @if pg
if [ "${RUN_MIGRATIONS:-true}" = "true" ] && [ -d db/migrations ]; then
  echo "Applying migrations..."
  node scripts/db-migrate.mjs up
fi
# @endif

echo "Starting..."
exec "$@"
