#!/usr/bin/env bash
# Docker demo driver.
#
# MODE=logrotate (default): use the real `logrotate` binary against a
#   scaled-down demo config (rotate at 20K instead of 10M) so you can see
#   rotation happen within a minute.
# MODE=custom: use scripts/rotate_logs.sh instead, same thresholds.
set -euo pipefail

MODE="${MODE:-logrotate}"
LOG_FILE=/var/log/myapp/app.log

echo "=== linux-log-rotation demo (MODE=$MODE) ==="
mkdir -p /var/log/myapp

./app/generate_logs.sh &
GEN_PID=$!
trap 'kill $GEN_PID 2>/dev/null || true' EXIT

sleep 1

case "$MODE" in
  logrotate)
    cp docker/demo-myapp.logrotate.conf /etc/logrotate.d/myapp-demo
    while true; do
      sleep 5
      echo "--- $(date '+%H:%M:%S') running: logrotate /etc/logrotate.d/myapp-demo ---"
      logrotate --verbose --state /tmp/logrotate-state /etc/logrotate.d/myapp-demo || true
      ls -la /var/log/myapp
    done
    ;;
  custom)
    while true; do
      sleep 5
      echo "--- $(date '+%H:%M:%S') running: rotate_logs.sh ---"
      ./scripts/rotate_logs.sh -f "$LOG_FILE" -s 20K -n 5 -c || true
      ls -la /var/log/myapp
    done
    ;;
  *)
    echo "Unknown MODE: $MODE (expected 'logrotate' or 'custom')" >&2
    exit 1
    ;;
esac
