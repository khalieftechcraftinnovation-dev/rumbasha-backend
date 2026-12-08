#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
BACKUP_SCRIPT="$SCRIPT_DIR/backup-production.sh"

grep -Fqx '  docker compose config --quiet' "$BACKUP_SCRIPT"
grep -Fqx '  compose_services="$(docker compose --profile tools config --services)"' "$BACKUP_SCRIPT"
grep -Fqx '  for service in backend postgres migrate; do' "$BACKUP_SCRIPT"

printf 'Compose preflight profile regression test passed.\n'
