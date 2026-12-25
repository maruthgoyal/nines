#!/bin/bash
# Tests the production server (Backend/) against a real Postgres made for this run.
# Needs Go, and Docker unless TEST_DATABASE_URL names a Postgres it may make databases in.
set -euo pipefail
cd "$(dirname "$0")/../Backend"

if [ -z "${TEST_DATABASE_URL:-}" ]; then
  id=$(docker run -d --rm -e POSTGRES_HOST_AUTH_METHOD=trust -p 127.0.0.1::5432 postgres:18)
  trap 'docker stop "$id" > /dev/null' EXIT
  for _ in $(seq 60); do docker exec "$id" pg_isready -q -h 127.0.0.1 && break; sleep 0.5; done
  export TEST_DATABASE_URL="postgres://postgres@$(docker port "$id" 5432/tcp)/postgres"
fi

test -z "$(gofmt -l .)" || { echo "Run gofmt -w on:"; gofmt -l .; exit 1; }
go vet ./...
go test -race ./...
