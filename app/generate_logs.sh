#!/usr/bin/env bash
# Demo log generator: writes a timestamped line to /var/log/myapp/app.log
# roughly once per second, so you can watch it grow and get rotated.
set -euo pipefail

LOG_DIR="${LOG_DIR:-/var/log/myapp}"
LOG_FILE="${LOG_DIR}/app.log"

mkdir -p "$LOG_DIR"
touch "$LOG_FILE"

LEVELS=("INFO" "DEBUG" "WARN" "ERROR")

echo "Generating demo logs into $LOG_FILE (Ctrl+C to stop)"

while true; do
  level="${LEVELS[$((RANDOM % ${#LEVELS[@]}))]}"
  printf '%s [%s] request_id=%06d payload="%s"\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" \
    "$level" \
    "$((RANDOM % 999999))" \
    "$(head -c 80 /dev/urandom | base64 | tr -d '\n')" \
    >> "$LOG_FILE"
  sleep 0.2
done
