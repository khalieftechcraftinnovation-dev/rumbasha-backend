#!/usr/bin/env bash
set -Eeuo pipefail

HEALTH_CHECK_TIMEOUT="${HEALTH_CHECK_TIMEOUT:-60}"
current_step="input validation"

on_error() {
  local exit_code=$?
  trap - ERR
  printf 'ERROR: deployment failed during %s (exit code %s).\n' "$current_step" "$exit_code" >&2
  if [[ "$current_step" == "database migration" ]]; then
    printf 'Migration was not rolled back. Inspect the migration and database state before retrying.\n' >&2
  fi
  exit "$exit_code"
}
trap on_error ERR

if [[ ! "$HEALTH_CHECK_TIMEOUT" =~ ^[0-9]+$ ]] || (( HEALTH_CHECK_TIMEOUT < 1 )); then
  printf 'ERROR: HEALTH_CHECK_TIMEOUT must be a positive number of seconds.\n' >&2
  exit 2
fi

current_step="changing to project directory"
cd /opt/rumbasha/backend

current_step="checking Git working tree"
if [[ -n "$(git status --porcelain)" ]]; then
  printf 'ERROR: working tree is not clean. Review or safely commit/stash changes before deploying.\n' >&2
  git status --short >&2
  exit 1
fi

current_step="checking Git branch"
branch="$(git branch --show-current)"
if [[ "$branch" != "main" ]]; then
  printf 'ERROR: expected branch main, found %s.\n' "$branch" >&2
  exit 1
fi

current_step="pre-deployment backup"
if [[ ! -r scripts/backup-production.sh ]]; then
  printf 'ERROR: scripts/backup-production.sh is missing or unreadable.\n' >&2
  printf 'Create and verify a production backup before deploying.\n' >&2
  exit 1
fi
bash ./scripts/backup-production.sh

current_step="pulling latest main"
git pull --ff-only origin main

current_step="building backend image"
docker compose build backend

current_step="database migration"
docker compose --profile tools run --rm migrate

current_step="recreating backend container"
docker compose up -d --force-recreate backend

current_step="waiting for backend health"
container_id="$(docker compose ps -q backend)"
if [[ -z "$container_id" ]]; then
  printf 'ERROR: Docker Compose did not return a backend container ID.\n' >&2
  exit 1
fi

deadline=$((SECONDS + HEALTH_CHECK_TIMEOUT))
health_status="starting"
while (( SECONDS <= deadline )); do
  container_state="$(docker inspect --format '{{.State.Status}}' "$container_id")"
  if [[ "$container_state" != "running" ]]; then
    printf 'ERROR: backend container state is %s.\n' "$container_state" >&2
    exit 1
  fi

  health_status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$container_id")"
  if [[ "$health_status" == "healthy" ]]; then
    break
  fi
  if [[ "$health_status" == "unhealthy" || "$health_status" == "missing" ]]; then
    printf 'ERROR: backend container health status is %s.\n' "$health_status" >&2
    exit 1
  fi
  sleep 2
done

if [[ "$health_status" != "healthy" ]]; then
  printf 'ERROR: backend did not become healthy within %s seconds (status: %s).\n' \
    "$HEALTH_CHECK_TIMEOUT" "$health_status" >&2
  exit 1
fi

current_step="checking HTTP health endpoint"
curl --fail --silent --show-error --max-time 5 http://localhost:8080/health >/dev/null

printf 'Deployment successful: backend is healthy at http://localhost:8080/health\n'
