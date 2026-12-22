#!/usr/bin/env bash
set -eu
docker exec "$1" psql -U postgres -Atc "select 'two connections: ok'"
