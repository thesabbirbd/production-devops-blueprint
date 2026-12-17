#!/usr/bin/env bash
# ==============================================================================
# generate_traffic_and_spike.sh — Generates baseline HTTP traffic followed by
# an intentional 500 error spike so Application, Host, and Container dashboards
# show realistic graphs and correlated Loki error logs for screenshots.
# ==============================================================================
set -euo pipefail

BASE_URL="${APP_URL:-http://localhost:8080}"

echo "=== 1. Sending 60 healthy requests to / and /health ==="
for i in $(seq 1 60); do
  curl -fsS "${BASE_URL}/" >/dev/null
  if (( i % 3 == 0 )); then
    curl -fsS "${BASE_URL}/health" >/dev/null
  fi
  sleep 0.2
done

echo "=== 2. Triggering intentional error spike (404 + 500 via /debug/error) ==="
echo "(Tip: Start app with ENABLE_DEBUG_ENDPOINTS=true to trigger real 500 errors)"
for _ in $(seq 1 20); do
  curl -s -o /dev/null "${BASE_URL}/debug/error" || true
  curl -s -o /dev/null "${BASE_URL}/nonexistent-route-test" || true
  sleep 0.25
done

echo "=== 3. Sending 30 recovery requests ==="
for _ in $(seq 1 30); do
  curl -fsS "${BASE_URL}/" >/dev/null
  sleep 0.2
done

echo "Done! Open Grafana at http://localhost:3000 (DevOps Assessment folder) to inspect metrics & Loki logs."
