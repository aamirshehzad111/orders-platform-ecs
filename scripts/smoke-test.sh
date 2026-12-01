#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${1:?usage: smoke-test.sh <base-url>}"
ORDERS_PATH="${ORDERS_PATH:-/orders}"
NOTIFY_PATH="${NOTIFY_PATH:-/notify}"

check() {
  local url="$1" expect="$2"
  for attempt in $(seq 1 10); do
    if body="$(curl -fsS --max-time 5 "$url")" && grep -q "$expect" <<<"$body"; then
      echo "OK   $url"
      return 0
    fi
    echo "wait $url (attempt $attempt)"
    sleep 6
  done
  echo "FAIL $url"
  return 1
}

check "$BASE_URL$ORDERS_PATH" '"orders"'
check "$BASE_URL$NOTIFY_PATH" '"notify-svc"'
echo "Smoke tests passed for $BASE_URL"
