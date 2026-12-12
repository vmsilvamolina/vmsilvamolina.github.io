#!/usr/bin/env bash
# Shared helpers. All Docker work happens inside a throwaway Lima VM, never on the host's Colima.
set -uo pipefail
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$LAB_DIR/results"; mkdir -p "$RESULTS"
VM="${VM:-dockerlab}"
c_hdr=$'\e[1;36m'; c_off=$'\e[0m'
hdr() { printf '\n%s== %s ==%s\n' "$c_hdr" "$*" "$c_off"; }
# Capture everything the calling script prints into results/<script-name>.txt
capture() { local n; n="$(basename "$0" .sh)"; exec > >(tee "$RESULTS/$n.txt") 2>&1; echo "# $n  $(date -u +%FT%TZ)"; }
# Run a bash script (stdin) inside the VM as root / as the default lima user
vm_root() { limactl shell --workdir / "$VM" sudo bash -s; }
vm_user() { limactl shell --workdir / "$VM" bash -s; }
