#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/backup-production.sh"

for source_path in internal/storage/local.go internal/storage/local_test.go; do
  if tracked_path_is_generated_directory "$source_path"; then
    printf 'Valid Go source path was rejected: %s\n' "$source_path" >&2
    exit 1
  fi
done

if ! tracked_path_is_generated_directory storage/upload.pdf; then
  printf 'Root storage path was not rejected.\n' >&2
  exit 1
fi

for generated_path in \
  vendor/module/file.go \
  internal/vendor/module/file.go \
  node_modules/package/file.js \
  internal/logs/app.log \
  bin/server \
  dist/app.js \
  cache/generated.bin
do
  if ! tracked_path_is_generated_directory "$generated_path"; then
    printf 'Generated/runtime path was not rejected: %s\n' "$generated_path" >&2
    exit 1
  fi
done

printf 'Tracked source/runtime path regression tests passed.\n'
