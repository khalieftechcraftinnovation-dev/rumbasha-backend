#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/backup-production.sh"

TEST_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TEST_ROOT"' EXIT

mkdir -p "$TEST_ROOT/host-storage" "$TEST_ROOT/other-storage" "$TEST_ROOT/legacy-volume" "$TEST_ROOT/empty"

storage_mount_is_allowed "bind" "$TEST_ROOT/host-storage" "" "/app/storage" \
  "$TEST_ROOT/host-storage" "" ||
  { printf 'Expected the configured bind mount to be accepted.\n' >&2; exit 1; }

if storage_mount_is_allowed "bind" "$TEST_ROOT/other-storage" "" "/app/storage" \
  "$TEST_ROOT/host-storage" ""; then
  printf 'Unexpected bind source was accepted.\n' >&2
  exit 1
fi

storage_mount_is_allowed "volume" "$TEST_ROOT/legacy-volume" "$LEGACY_STORAGE_VOLUME" \
  "/app/storage" "$TEST_ROOT/host-storage" "$TEST_ROOT/legacy-volume" ||
  { printf 'Expected the exact legacy volume to be accepted.\n' >&2; exit 1; }

if storage_mount_is_allowed "volume" "$TEST_ROOT/legacy-volume" "unapproved_volume" \
  "/app/storage" "$TEST_ROOT/host-storage" "$TEST_ROOT/legacy-volume"; then
  printf 'Unexpected volume name was accepted.\n' >&2
  exit 1
fi

if storage_mount_is_allowed "volume" "$TEST_ROOT/other-storage" "$LEGACY_STORAGE_VOLUME" \
  "/app/storage" "$TEST_ROOT/host-storage" "$TEST_ROOT/legacy-volume"; then
  printf 'Legacy volume with an unexpected source was accepted.\n' >&2
  exit 1
fi

if storage_mount_is_allowed "volume" "$TEST_ROOT/legacy-volume" "$LEGACY_STORAGE_VOLUME" \
  "/unexpected/path" "$TEST_ROOT/host-storage" "$TEST_ROOT/legacy-volume"; then
  printf 'Unexpected mount destination was accepted.\n' >&2
  exit 1
fi

if storage_mount_is_allowed "tmpfs" "$TEST_ROOT/host-storage" "" "/app/storage" \
  "$TEST_ROOT/host-storage" ""; then
  printf 'Unexpected mount type was accepted.\n' >&2
  exit 1
fi

tar -czf "$TEST_ROOT/empty-storage.tar.gz" -C "$TEST_ROOT/empty" .
tar -tzf "$TEST_ROOT/empty-storage.tar.gz" >/dev/null

printf 'Storage mount validation and empty archive tests passed.\n'
