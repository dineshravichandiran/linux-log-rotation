#!/usr/bin/env bash
#
# rotate_logs.sh - a dependency-free log rotation implementation.
#
# Use this on systems where you can't rely on logrotate, or as a reference
# for how logrotate-style rotation actually works under the hood.
#
# Rotation scheme (classic "rotate and shift"):
#   app.log         -> app.log.1
#   app.log.1       -> app.log.2.gz  (older files are compressed)
#   app.log.2.gz    -> app.log.3.gz
#   ...
#   app.log.N.gz    -> deleted
#
# Usage:
#   rotate_logs.sh -f /var/log/myapp/app.log -s 5M -n 5 -c
#
# Options:
#   -f FILE     Log file to rotate (required)
#   -s SIZE     Only rotate if FILE is >= SIZE (supports K/M/G suffix, e.g. 10M)
#               Omit to always rotate regardless of size (useful for cron/time-based rotation).
#   -n COUNT    Number of rotated copies to keep (default: 7)
#   -c          Compress rotated files with gzip (skips the newest rotation, app.log.1,
#               matching logrotate's "delaycompress" behavior)
#   -p CMD      Post-rotate command to run after rotation (e.g. "systemctl reload myapp"
#               or "kill -HUP $(cat /var/run/myapp.pid)"). Run via `sh -c`.
#   -h          Show this help
#
# Exit codes: 0 success/no-op, 1 usage error, 2 lock held by another run.

set -euo pipefail

usage() { grep '^#' "$0" | sed -n '2,29p' | sed 's/^# \{0,1\}//'; }

LOG_FILE=""
MAX_SIZE=""
KEEP=7
COMPRESS=0
POST_CMD=""

while getopts ":f:s:n:cp:h" opt; do
  case "$opt" in
    f) LOG_FILE="$OPTARG" ;;
    s) MAX_SIZE="$OPTARG" ;;
    n) KEEP="$OPTARG" ;;
    c) COMPRESS=1 ;;
    p) POST_CMD="$OPTARG" ;;
    h) usage; exit 0 ;;
    \?) echo "Unknown option: -$OPTARG" >&2; usage; exit 1 ;;
    :) echo "Option -$OPTARG requires an argument" >&2; exit 1 ;;
  esac
done

if [[ -z "$LOG_FILE" ]]; then
  echo "Error: -f FILE is required" >&2
  usage
  exit 1
fi

# --- helpers ---------------------------------------------------------------

size_to_bytes() {
  local s="$1"
  local num unit
  num="${s%[KkMmGg]}"
  unit="${s: -1}"
  case "$unit" in
    K|k) echo $(( num * 1024 )) ;;
    M|m) echo $(( num * 1024 * 1024 )) ;;
    G|g) echo $(( num * 1024 * 1024 * 1024 )) ;;
    *)   echo "$s" ;; # plain byte count, no suffix
  esac
}

file_size() {
  # portable stat: GNU (-c) vs BSD/macOS (-f)
  stat -c%s "$1" 2>/dev/null || stat -f%z "$1"
}

# --- locking: prevent overlapping runs (e.g. two cron jobs firing at once) -

LOCK_FILE="/tmp/$(basename "$LOG_FILE").rotate.lock"
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "Another rotation of $LOG_FILE is already running (lock: $LOCK_FILE)" >&2
  exit 2
fi

# --- main --------------------------------------------------------------

if [[ ! -f "$LOG_FILE" ]]; then
  echo "Nothing to rotate: $LOG_FILE does not exist" >&2
  exit 0
fi

if [[ -n "$MAX_SIZE" ]]; then
  threshold=$(size_to_bytes "$MAX_SIZE")
  current=$(file_size "$LOG_FILE")
  if (( current < threshold )); then
    echo "Skipping rotation: $LOG_FILE is ${current} bytes (< ${threshold})"
    exit 0
  fi
fi

echo "Rotating $LOG_FILE (keep=$KEEP, compress=$COMPRESS)"

# Shift existing rotated files up by one, oldest first so we don't clobber.
# Start at KEEP (not KEEP-1): a file already sitting at the last retained
# index must be pruned here, otherwise it's orphaned and can later get
# silently clobbered by the compression pass below.
for (( i = KEEP; i >= 1; i-- )); do
  src_plain="${LOG_FILE}.${i}"
  src_gz="${LOG_FILE}.${i}.gz"
  dst_index=$(( i + 1 ))

  if [[ -f "$src_gz" ]]; then
    if (( dst_index > KEEP )); then
      rm -f "$src_gz"
    else
      mv -f "$src_gz" "${LOG_FILE}.${dst_index}.gz"
    fi
  elif [[ -f "$src_plain" ]]; then
    if (( dst_index > KEEP )); then
      rm -f "$src_plain"
    else
      mv -f "$src_plain" "${LOG_FILE}.${dst_index}"
    fi
  fi
done

# Drop anything beyond the retention window that the loop above didn't reach.
find "$(dirname "$LOG_FILE")" -maxdepth 1 \
  -name "$(basename "$LOG_FILE").*" \
  \( -name "*.[0-9]*" -o -name "*.[0-9]*.gz" \) \
  2>/dev/null | while read -r f; do
    idx=$(echo "$f" | grep -oE '[0-9]+' | head -1)
    if [[ -n "$idx" && "$idx" -gt "$KEEP" ]]; then
      rm -f "$f"
    fi
done

# Move the live log to .1, then recreate the original so the writing
# process (which may still hold the old inode open) can keep writing.
mv -f "$LOG_FILE" "${LOG_FILE}.1"
: > "$LOG_FILE"
# Preserve ownership/permissions on the freshly created file.
ref_perm_source="${LOG_FILE}.1"
chmod --reference="$ref_perm_source" "$LOG_FILE" 2>/dev/null || true
chown --reference="$ref_perm_source" "$LOG_FILE" 2>/dev/null || true

# Compress everything from .2 upward now that the shift made room;
# .1 is left uncompressed (delaycompress-style) so any process still
# flushing buffered writes to the old inode doesn't write into a .gz.
if (( COMPRESS == 1 )); then
  for f in "${LOG_FILE}".[2-9]*; do
    [[ -f "$f" ]] || continue
    [[ "$f" == *.gz ]] && continue
    gzip -f "$f"
  done
fi

if [[ -n "$POST_CMD" ]]; then
  echo "Running post-rotate command: $POST_CMD"
  sh -c "$POST_CMD"
fi

echo "Rotation complete."
