#!/usr/bin/env bash
set -e

if [ "$RAILS_ENV" = "development" ]; then
  echo "[DEV] db:create + migrate"
  bundle exec rails db:create db:migrate || true
fi

exec "$@"
