#!/bin/zsh
# Tampilkan status health semua upstream Kong (Admin API :8001)
ADMIN=${KONG_ADMIN:-http://localhost:8001}

for name in $(curl -s "$ADMIN/upstreams" | grep -oE '"name":"[^"]*"' | cut -d'"' -f4); do
  health=$(curl -s "$ADMIN/upstreams/$name/health")
  target=$(echo "$health" | grep -oE '"target":"[^"]*"' | head -1 | cut -d'"' -f4)
  hstate=$(echo "$health" | grep -oE '"health":"[A-Z_]*"' | head -1 | cut -d'"' -f4)
  case "$hstate" in
    HEALTHY) icon="✅" ;;
    UNHEALTHY|DNS_ERROR) icon="❌" ;;
    *) icon="⚠️ " ;;
  esac
  printf "%s %-20s %-15s %s\n" "$icon" "$name" "$target" "$hstate"
done
