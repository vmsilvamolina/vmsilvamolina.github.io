#!/usr/bin/env bash
# Phase 2: self-managed MySQL Enterprise 9.7 in Docker (image is amd64-only, so it can't run on the A1 VM).
# Network ddmnet 10.0.2.0/24: server 10.0.2.10, client 10.0.2.132 -> 'agent_ai'@'10.0.2.%' matches as in the post.
set -uo pipefail
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$LAB_DIR/results/ee"; KEYS="$LAB_DIR/keys"; mkdir -p "$RESULTS" "$KEYS"
IMG="${EE_IMAGE:-container-registry.oracle.com/mysql/enterprise-server:9.7}"
c_ok=$'\e[32m'; c_bad=$'\e[31m'; c_dim=$'\e[2m'; c_hdr=$'\e[1;36m'; c_off=$'\e[0m'
hdr()  { printf '\n%s== %s ==%s\n' "$c_hdr" "$*" "$c_off"; }
pass() { printf '%sPASS%s %s\n' "$c_ok" "$c_off" "$*"; echo "PASS | $*" >> "$RESULTS/summary.txt"; }
fail() { printf '%sFAIL%s %s\n' "$c_bad" "$c_off" "$*"; echo "FAIL | $*" >> "$RESULTS/summary.txt"; }
note() { printf 'NOTE %s\n' "$*"; echo "NOTE | $*" >> "$RESULTS/summary.txt"; }
sql() { # persona file
  printf "%s$ mysql (as %s) < %s%s\n" "$c_dim" "$1" "${2#$LAB_DIR/}" "$c_off"
  docker exec -i ddm-client mysql --defaults-extra-file="/ddm/$1.cnf" --force --unbuffered -vvv --table 2>&1 < "$2"
}
q() { docker exec -i ddm-client mysql --defaults-extra-file="/ddm/$1.cnf" -N -B -e "$2" 2>&1; }
