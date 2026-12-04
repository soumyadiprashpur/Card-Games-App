#!/usr/bin/env bash
# Online backup of the room database (PLAN-friends §0: nightly backup).
#
# Usage: tool/backup.sh [DB_PATH] [BACKUP_DIR]
#   DB_PATH     default: $SQLITE_PATH or /var/lib/cardgame/rooms.db
#   BACKUP_DIR  default: $BACKUP_DIR  or /var/backups/cardgame
# Env:
#   KEEP_DAYS   delete local backups older than this (default 14)
#   OCI_BUCKET  if set and the `oci` CLI is installed, also upload the file
#               to this Oracle Object Storage bucket.
#
# Safe while the server runs: sqlite3's .backup takes a consistent snapshot
# (WAL mode lets the server keep writing). Needs: apt install sqlite3 gzip
#
# Cron (as the service user), every night at 03:17:
#   17 3 * * * /opt/cardgame/tool/backup.sh >>/var/log/cardgame-backup.log 2>&1
set -euo pipefail

DB="${1:-${SQLITE_PATH:-/var/lib/cardgame/rooms.db}}"
DIR="${2:-${BACKUP_DIR:-/var/backups/cardgame}}"
KEEP_DAYS="${KEEP_DAYS:-14}"

command -v sqlite3 >/dev/null || { echo "backup: sqlite3 CLI not found (apt install sqlite3)" >&2; exit 2; }
[ -f "$DB" ] || { echo "backup: no database at $DB" >&2; exit 2; }
mkdir -p "$DIR"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BASE="$(basename "$DB")"
OUT="$DIR/${BASE%.*}-$STAMP.db"
TMP="$OUT.partial"

# .timeout waits for the server's write lock instead of failing at once.
sqlite3 "$DB" ".timeout 10000" ".backup '$TMP'"

CHECK="$(sqlite3 "$TMP" 'PRAGMA integrity_check;')"
if [ "$CHECK" != "ok" ]; then
  echo "backup: integrity_check failed for $TMP: $CHECK" >&2
  rm -f "$TMP"
  exit 1
fi
ROOMS="$(sqlite3 "$TMP" 'SELECT COUNT(*) FROM rooms;')"

mv "$TMP" "$OUT"
gzip -9 "$OUT"
OUT="$OUT.gz"
echo "backup: $(date -u +%FT%TZ) wrote $OUT ($ROOMS rooms, $(du -h "$OUT" | cut -f1))"

if [ -n "${OCI_BUCKET:-}" ]; then
  if command -v oci >/dev/null; then
    oci os object put --bucket-name "$OCI_BUCKET" --file "$OUT" \
      --name "$(basename "$OUT")" --no-multipart --force >/dev/null
    echo "backup: uploaded to bucket $OCI_BUCKET"
  else
    echo "backup: OCI_BUCKET set but oci CLI missing; kept local copy only" >&2
  fi
fi

find "$DIR" -maxdepth 1 -name "${BASE%.*}-*.db.gz" -type f -mtime +"$KEEP_DAYS" -delete
