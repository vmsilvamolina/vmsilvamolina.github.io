#!/usr/bin/env bash
# Shared helpers. Source from every script.
set -uo pipefail

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$LAB_DIR/results"
KEYS="$LAB_DIR/keys"
mkdir -p "$RESULTS" "$KEYS"

[[ -f "$LAB_DIR/lab.env" ]] || { echo "Missing $LAB_DIR/lab.env (copy lab.env.example)"; exit 1; }
# shellcheck disable=SC1091
source "$LAB_DIR/lab.env"
export OCI_CLI_PROFILE SUPPRESS_LABEL_WARNING=True
SSH_KEY="${SSH_KEY/#\~/$HOME}"

c_ok=$'\e[32m'; c_bad=$'\e[31m'; c_dim=$'\e[2m'; c_hdr=$'\e[1;36m'; c_off=$'\e[0m'

hdr()  { printf '\n%s== %s ==%s\n' "$c_hdr" "$*" "$c_off"; }
run()  { printf "%s$ %s%s\n" "$c_dim" "$*" "$c_off" >&2; "$@"; }
pass() { printf '%sPASS%s %s\n' "$c_ok" "$c_off" "$*"; echo "PASS | $*" >> "$RESULTS/summary.txt"; }
fail() { printf '%sFAIL%s %s\n' "$c_bad" "$c_off" "$*"; echo "FAIL | $*" >> "$RESULTS/summary.txt"; }
note() { printf 'NOTE %s\n' "$*"; echo "NOTE | $*" >> "$RESULTS/summary.txt"; }

set_env() { # set_env KEY VALUE -> persist into lab.env
  local k="$1" v="$2"
  if grep -q "^export $k=" "$LAB_DIR/lab.env"; then
    sed -i '' "s|^export $k=.*|export $k=$v|" "$LAB_DIR/lab.env"
  else
    echo "export $k=$v" >> "$LAB_DIR/lab.env"
  fi
  export "$k=$v"
}

tfo() { (cd "$LAB_DIR/infra" && terraform output -raw "$1"); }

vm() { # run a command on the app VM
  ssh -q -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$KEYS/known_hosts" \
      -o ConnectTimeout=10 -i "$SSH_KEY" "opc@$(tfo vm_public_ip)" "$@"
}

# sql PERSONA FILE -> runs the file on the VM as that persona, echoing every statement and error
sql() {
  local persona="$1" file="$2"
  printf "%s$ mysql (as %s) < %s%s\n" "$c_dim" "$persona" "${file#$LAB_DIR/}" "$c_off"
  vm "mysql --defaults-extra-file=.ddm/$persona.cnf --force --unbuffered -vvv --table 2>&1" < "$file"
}

# q PERSONA "SQL" -> one statement, plain output
q() { vm "mysql --defaults-extra-file=.ddm/$1.cnf -N -B -e \"$2\" 2>&1"; }
