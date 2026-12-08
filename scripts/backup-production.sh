#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

PROJECT_DIR="/opt/rumbasha/backend"
BACKUP_ROOT="/opt/rumbasha/backups"
STORAGE_HOST_DIR="/opt/rumbasha/storage"
STORAGE_CONTAINER_DIR="/app/storage"
LEGACY_STORAGE_VOLUME="backend_backend_storage"
RETENTION_COUNT=3
BACKUP_FORMAT="rumbasha-production-backup-v1"

current_step="startup"
TEMP_DIR=""
POSTGRES_CONTAINER_ID=""

log() {
  printf '[INFO] %s\n' "$*"
}

fail() {
  printf '[ERROR] %s\n' "$*" >&2
  exit 1
}

on_error() {
  local exit_code=$?
  trap - ERR
  printf '[ERROR] Backup failed during %s (exit code %s).\n' "$current_step" "$exit_code" >&2
  exit "$exit_code"
}

cleanup() {
  if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" && ! -L "$TEMP_DIR" ]]; then
    if [[ "$TEMP_DIR" == "$BACKUP_ROOT"/.backup-incomplete.* ]]; then
      rm -rf -- "$TEMP_DIR"
    fi
  fi
}

latest_version() {
  local root=$1
  local path name digits number highest=0
  shopt -s nullglob
  for path in "$root"/version-*; do
    name=${path##*/}
    if [[ "$name" =~ ^version-([0-9]+)$ ]]; then
      digits=${BASH_REMATCH[1]}
      number=$((10#$digits))
      if (( number > highest )); then
        highest=$number
      fi
    fi
  done
  printf '%s\n' "$highest"
}

tracked_path_is_generated_directory() {
  case "/$1/" in
    */vendor/*|*/node_modules/*|*/logs/*|/storage/*|*/bin/*|*/dist/*|*/cache/*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

storage_mount_is_allowed() {
  local mount_type=$1
  local mount_source=$2
  local mount_name=$3
  local mount_destination=$4
  local expected_host_dir=$5
  local expected_legacy_volume_source=$6
  local mount_source_real expected_source_real

  [[ "$mount_destination" == "$STORAGE_CONTAINER_DIR" ]] || return 1
  [[ -n "$mount_source" ]] || return 1
  mount_source_real="$(realpath -e -- "$mount_source")" || return 1
  [[ -d "$mount_source_real" && -r "$mount_source_real" && -x "$mount_source_real" ]] ||
    return 1

  case "$mount_type" in
    bind)
      [[ -z "$mount_name" ]] || return 1
      [[ -d "$expected_host_dir" && ! -L "$expected_host_dir" ]] || return 1
      [[ "$(realpath -e -- "$expected_host_dir")" == "$expected_host_dir" ]] || return 1
      [[ -r "$expected_host_dir" && -x "$expected_host_dir" ]] || return 1
      [[ "$mount_source_real" == "$expected_host_dir" ]]
      ;;
    volume)
      [[ "$mount_name" == "$LEGACY_STORAGE_VOLUME" ]] || return 1
      [[ -n "$expected_legacy_volume_source" ]] || return 1
      expected_source_real="$(realpath -e -- "$expected_legacy_volume_source")" || return 1
      [[ "$mount_source_real" == "$expected_source_real" ]]
      ;;
    *)
      return 1
      ;;
  esac
}

backup_dir_is_valid() {
  local dir=$1
  local expected_version=${2:-${dir##*/}}
  local info="$dir/backup-info.txt"

  [[ -d "$dir" && ! -L "$dir" ]] || return 1
  [[ -s "$dir/source-code.tar.gz" && -s "$dir/database.dump" &&
    -s "$dir/storage.tar.gz" && -s "$info" ]] || return 1
  grep -Fqx "Backup format: $BACKUP_FORMAT" "$info" || return 1
  grep -Fqx "Backup version: $expected_version" "$info" || return 1
  grep -Fqx "Source archive validation: PASS" "$info" || return 1
  grep -Fqx "Database dump validation: PASS" "$info" || return 1
  grep -Fqx "Storage archive validation: PASS" "$info" || return 1
  tar -tzf "$dir/source-code.tar.gz" >/dev/null 2>&1 || return 1
  tar -tzf "$dir/storage.tar.gz" >/dev/null 2>&1 || return 1
  docker exec -i "$POSTGRES_CONTAINER_ID" pg_restore --list \
    <"$dir/database.dump" >/dev/null 2>&1 || return 1
}

safe_version_dir() {
  local path=$1
  local name canonical
  name=${path##*/}
  [[ "$name" =~ ^version-[0-9]+$ ]] || return 1
  [[ -d "$path" && ! -L "$path" ]] || return 1
  canonical="$(realpath -e -- "$path")" || return 1
  [[ "$canonical" == "$BACKUP_ROOT/$name" ]]
}

valid_backup_versions() {
  local path name version
  local -a candidates=()
  shopt -s nullglob
  for path in "$BACKUP_ROOT"/version-*; do
    name=${path##*/}
    [[ "$name" =~ ^version-([0-9]+)$ ]] || continue
    version=${BASH_REMATCH[1]}
    [[ -d "$path" && ! -L "$path" ]] || continue
    if backup_dir_is_valid "$path"; then
      candidates+=("$version:$name")
    fi
  done
  if ((${#candidates[@]} > 0)); then
    printf '%s\n' "${candidates[@]}" | sort -t: -k1,1n
  fi
}

apply_retention() {
  local count remove_count i entry path
  local -a backups=()

  mapfile -t backups < <(valid_backup_versions)
  count=${#backups[@]}
  if (( count <= RETENTION_COUNT )); then
    return 0
  fi

  remove_count=$((count - RETENTION_COUNT))
  for ((i = 0; i < remove_count; i++)); do
    entry=${backups[$i]}
    path="$BACKUP_ROOT/${entry#*:}"
    safe_version_dir "$path" || fail "Refusing to remove an unsafe backup path: $path"
  done

  log "Removing $remove_count oldest validated backup(s)..."
  for ((i = 0; i < remove_count; i++)); do
    entry=${backups[$i]}
    path="$BACKUP_ROOT/${entry#*:}"
    safe_version_dir "$path" || fail "Backup path changed during retention: $path"
    rm -rf -- "$path"
  done
}

assert_healthy_service() {
  local service=$1
  local container_id state health
  container_id="$(docker compose ps -q "$service")"
  [[ -n "$container_id" && "$container_id" != *$'\n'* ]] ||
    fail "Expected exactly one running Compose container for service '$service'."
  state="$(docker inspect --format '{{.State.Status}}' "$container_id")"
  [[ "$state" == "running" ]] || fail "Compose service '$service' is not running."
  health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$container_id")"
  [[ "$health" == "healthy" ]] || fail "Compose service '$service' is not healthy (status: $health)."
  printf '%s\n' "$container_id"
}

main() {
  local os compose_services repo_root branch commit project_name remote_url
  local postgres_id backend_id backend_image postgres_version
  local storage_path storage_mounts storage_mount_source storage_type storage_name
  local storage_mount_count storage_volume_source storage_kb
  local database_bytes source_bytes storage_bytes total_bytes required_bytes free_bytes
  local latest_version_number next_version final_dir timestamp
  local source_size database_size storage_size
  local tracked_file tracked_base unsafe_tracked_files=0
  local mount_destination mount_type mount_source mount_name
  local -a current_versions=()
  local entry

  trap on_error ERR
  trap cleanup EXIT

  [[ $# -eq 0 ]] || fail "This script does not accept arguments."
  os="$(uname -s)"
  [[ "$os" == "Linux" ]] || fail "Run this backup script on Linux (Ubuntu production VPS)."
  [[ "$EUID" -eq 0 ]] || fail "Run this script as root so backup files can be protected."
  command -v docker >/dev/null 2>&1 || fail "Docker is not installed or not on PATH."
  command -v flock >/dev/null 2>&1 || fail "flock is required for backup locking."
  for utility in awk df grep gzip realpath sort stat tar; do
    command -v "$utility" >/dev/null 2>&1 || fail "Required utility '$utility' is missing."
  done
  docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is unavailable."

  [[ -d "$PROJECT_DIR" ]] || fail "Production project directory not found: $PROJECT_DIR"
  cd "$PROJECT_DIR"
  repo_root="$(git rev-parse --show-toplevel)"
  [[ "$(realpath -e -- "$repo_root")" == "$(realpath -e -- "$PROJECT_DIR")" ]] ||
    fail "The configured production directory is not the Git repository root."
  [[ -f docker-compose.yml ]] || fail "docker-compose.yml is missing from $PROJECT_DIR."

  if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
    git status --short >&2
    fail "Git working tree must be clean before creating a source snapshot."
  fi
  branch="$(git branch --show-current)"
  [[ "$branch" == "main" ]] || fail "Expected production branch main, found '$branch'."

  while IFS= read -r -d '' tracked_file; do
    tracked_base=${tracked_file##*/}
    if [[ "$tracked_base" == ".env" ||
      ( "$tracked_base" == .env.* && "$tracked_base" != ".env.example" ) ]]; then
      printf '[ERROR] Secret-like environment file is tracked by Git: %s\n' "$tracked_file" >&2
      unsafe_tracked_files=1
    fi
    if tracked_path_is_generated_directory "$tracked_file"; then
      printf '[ERROR] Generated/runtime directory is tracked by Git: %s\n' "$tracked_file" >&2
      unsafe_tracked_files=1
    fi
    case "$tracked_base" in
      *.exe|*.test|*.log|*.tmp|*.dump|*.backup|*.sql.gz)
        printf '[ERROR] Generated/runtime file is tracked by Git: %s\n' "$tracked_file" >&2
        unsafe_tracked_files=1
        ;;
    esac
  done < <(git ls-files -z)
  (( unsafe_tracked_files == 0 )) ||
    fail "Untrack secret or generated/runtime files before backing up source."

  mkdir -p -- "$BACKUP_ROOT"
  [[ ! -L "$BACKUP_ROOT" ]] || fail "Backup root must not be a symbolic link."
  [[ "$(realpath -e -- "$BACKUP_ROOT")" == "$BACKUP_ROOT" ]] ||
    fail "Backup root resolves outside its configured path."
  chown root:root "$BACKUP_ROOT"
  chmod 700 "$BACKUP_ROOT"
  exec 9>"$BACKUP_ROOT/.backup.lock"
  chmod 600 "$BACKUP_ROOT/.backup.lock"
  flock -n 9 || fail "Another production backup is already running."

  current_step="Docker Compose preflight"
  log "Checking Docker and Compose configuration..."
  docker compose config --quiet
  compose_services="$(docker compose --profile tools config --services)"
  for service in backend postgres migrate; do
    printf '%s\n' "$compose_services" | grep -Fxq "$service" ||
      fail "Required Compose service '$service' is not configured."
  done

  current_step="container health checks"
  log "Checking PostgreSQL..."
  postgres_id="$(assert_healthy_service postgres)"
  backend_id="$(assert_healthy_service backend)"
  POSTGRES_CONTAINER_ID="$postgres_id"
  postgres_version="$(docker exec "$postgres_id" postgres --version)"
  backend_image="$(docker inspect --format '{{.Config.Image}}' "$backend_id")"
  [[ -n "$backend_image" ]] || fail "Could not identify the backend image for storage inspection."

  current_step="storage mount preflight"
  log "Checking storage directory and Docker mount..."
  storage_path="$(docker exec "$backend_id" sh -eu -c '
    dir=${STORAGE_DIR:-./storage}
    case "$dir" in
      /*) ;;
      *) dir="${PWD%/}/$dir" ;;
    esac
    cd "$dir"
    pwd -P
  ')"
  [[ "$storage_path" == /* ]] || fail "Could not resolve the application's storage directory."
  [[ "$storage_path" == "$STORAGE_CONTAINER_DIR" ]] ||
    fail "Production STORAGE_DIR must resolve to $STORAGE_CONTAINER_DIR, found '$storage_path'."
  storage_mounts="$(docker inspect --format '{{range .Mounts}}{{printf "%s|%s|%s|%s\n" .Destination .Type .Source .Name}}{{end}}' "$backend_id")"
  storage_mount_source=""
  storage_type=""
  storage_name=""
  storage_mount_count=0
  while IFS='|' read -r mount_destination mount_type mount_source mount_name; do
    if [[ "$mount_destination" == "$storage_path" ]]; then
      storage_mount_count=$((storage_mount_count + 1))
      storage_mount_source="$mount_source"
      storage_type="$mount_type"
      storage_name="$mount_name"
    fi
  done <<<"$storage_mounts"
  [[ "$storage_mount_count" -eq 1 ]] ||
    fail "Expected exactly one Docker mount at $STORAGE_CONTAINER_DIR."

  storage_volume_source=""
  if [[ "$storage_type" == "volume" ]]; then
    [[ "$storage_name" == "$LEGACY_STORAGE_VOLUME" ]] ||
      fail "Only the temporary legacy volume '$LEGACY_STORAGE_VOLUME' is accepted during migration."
    storage_volume_source="$(docker volume inspect --format '{{.Mountpoint}}' "$LEGACY_STORAGE_VOLUME")" ||
      fail "Could not inspect legacy storage volume '$LEGACY_STORAGE_VOLUME'."
  fi
  storage_mount_is_allowed "$storage_type" "$storage_mount_source" "$storage_name" \
    "$storage_path" "$STORAGE_HOST_DIR" "$storage_volume_source" ||
    fail "Unexpected storage mount: type='$storage_type', name='$storage_name', source='$storage_mount_source', destination='$storage_path'."
  case "$storage_type" in
    bind)
      log "Storage bind mount confirmed: $storage_mount_source -> $STORAGE_CONTAINER_DIR"
      ;;
    volume)
      log "Temporary legacy storage volume confirmed: $storage_name ($storage_mount_source) -> $STORAGE_CONTAINER_DIR"
      ;;
  esac

  current_step="disk space preflight"
  database_bytes="$(docker exec "$postgres_id" sh -eu -c '
    PGPASSWORD="$POSTGRES_PASSWORD" psql --no-password \
      -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Atqc \
      "SELECT pg_database_size(current_database())"
  ')"
  [[ "$database_bytes" =~ ^[0-9]+$ ]] || fail "Could not determine PostgreSQL database size."
  storage_kb_line="$(docker run --rm --pull=never --network none \
    --volumes-from "$backend_id:ro" --user 0:0 --entrypoint /bin/sh "$backend_image" \
    -eu -c 'du -sk "$1"' _ "$storage_path")"
  storage_kb="$(printf '%s\n' "$storage_kb_line" | awk 'NR == 1 {print $1}')"
  [[ "$storage_kb" =~ ^[0-9]+$ ]] || fail "Could not determine storage directory size."
  storage_bytes=$((storage_kb * 1024))
  source_bytes="$(git ls-tree -rl HEAD | awk '$4 ~ /^[0-9]+$/ {total += $4} END {printf "%.0f\n", total}')"
  [[ "$source_bytes" =~ ^[0-9]+$ ]] || fail "Could not estimate source archive size."
  total_bytes=$((database_bytes + storage_bytes + source_bytes))
  required_bytes=$((total_bytes + total_bytes / 10 + 268435456))

  free_bytes="$(df -Pk "$BACKUP_ROOT" | awk 'END {printf "%.0f\n", $4 * 1024}')"
  [[ "$free_bytes" =~ ^[0-9]+$ ]] || fail "Could not determine free disk space."
  (( free_bytes >= required_bytes )) ||
    fail "Insufficient free disk space; need approximately $required_bytes bytes."

  current_step="backup staging"
  latest_version_number="$(latest_version "$BACKUP_ROOT")"
  next_version=$((latest_version_number + 1))
  final_dir="$BACKUP_ROOT/version-$next_version"
  [[ ! -e "$final_dir" && ! -L "$final_dir" ]] ||
    fail "Next version path already exists: $final_dir"
  TEMP_DIR="$(mktemp -d "$BACKUP_ROOT/.backup-incomplete.XXXXXX")"
  chmod 700 "$TEMP_DIR"

  log "Latest backup version: $latest_version_number"
  log "Creating backup version: $next_version"
  printf '========================================\n'
  printf 'RUMBASHA PRODUCTION BACKUP\n'
  printf '========================================\n\n'

  current_step="source code backup"
  log "Backing up source code..."
  commit="$(git rev-parse HEAD)"
  remote_url="$(git remote get-url origin)"
  project_name="${remote_url##*/}"
  project_name="${project_name%.git}"
  [[ -n "$project_name" ]] || fail "Could not determine project name from Git origin."
  git archive --format=tar HEAD | gzip -n >"$TEMP_DIR/source-code.tar.gz"
  [[ -s "$TEMP_DIR/source-code.tar.gz" ]] || fail "Source archive is empty."

  current_step="PostgreSQL backup"
  log "Backing up PostgreSQL..."
  docker exec "$postgres_id" sh -eu -c '
    PGPASSWORD="$POSTGRES_PASSWORD" exec pg_dump --no-password \
      -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"
  ' >"$TEMP_DIR/database.dump"
  [[ -s "$TEMP_DIR/database.dump" ]] || fail "PostgreSQL dump is empty."

  current_step="storage backup"
  log "Backing up mounted storage..."
  docker run --rm --pull=never --network none \
    --volumes-from "$backend_id:ro" --user 0:0 \
    --entrypoint /bin/sh "$backend_image" \
    -eu -c 'tar -czf - -C "$1" .' _ "$storage_path" >"$TEMP_DIR/storage.tar.gz"
  [[ -s "$TEMP_DIR/storage.tar.gz" ]] || fail "Storage archive is empty."

  current_step="backup validation"
  log "Validating backup files..."
  tar -tzf "$TEMP_DIR/source-code.tar.gz" >/dev/null ||
    fail "Source archive validation failed."
  docker exec -i "$postgres_id" pg_restore --list \
    <"$TEMP_DIR/database.dump" >/dev/null ||
    fail "PostgreSQL dump validation failed."
  tar -tzf "$TEMP_DIR/storage.tar.gz" >/dev/null ||
    fail "Storage archive validation failed."

  timestamp="$(TZ=Asia/Jakarta date '+%Y-%m-%d %H:%M:%S %Z (%:z)')"
  source_size="$(stat -c '%s' "$TEMP_DIR/source-code.tar.gz")"
  database_size="$(stat -c '%s' "$TEMP_DIR/database.dump")"
  storage_size="$(stat -c '%s' "$TEMP_DIR/storage.tar.gz")"
  cat >"$TEMP_DIR/backup-info.txt" <<EOF
Backup format: $BACKUP_FORMAT
Backup version: version-$next_version
Timestamp: $timestamp
Project name: $project_name
Git branch: $branch
Git commit: $commit
PostgreSQL version: $postgres_version
Database dump size: $database_size bytes
Source archive size: $source_size bytes
Storage archive size: $storage_size bytes
Storage mount type: $storage_type
Storage mount source: $storage_mount_source
Storage mount name: ${storage_name:-none}
Source archive validation: PASS
Database dump validation: PASS
Storage archive validation: PASS
EOF
  chmod 600 "$TEMP_DIR/source-code.tar.gz" "$TEMP_DIR/database.dump" \
    "$TEMP_DIR/storage.tar.gz" "$TEMP_DIR/backup-info.txt"
  backup_dir_is_valid "$TEMP_DIR" "version-$next_version" ||
    fail "Staged backup failed final validation; existing backups were retained."

  current_step="publishing validated backup"
  mv -T -- "$TEMP_DIR" "$final_dir"
  TEMP_DIR=""

  current_step="retention policy"
  log "Applying retention policy..."
  apply_retention

  mapfile -t current_versions < <(valid_backup_versions)
  printf '\n[SUCCESS] Backup version-%s completed.\n\n' "$next_version"
  printf 'Current backups:\n'
  for entry in "${current_versions[@]}"; do
    printf -- '- %s\n' "${entry#*:}"
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
