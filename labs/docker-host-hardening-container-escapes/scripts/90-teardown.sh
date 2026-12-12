#!/usr/bin/env bash
# Destroy the throwaway VM. Colima is untouched.
source "$(dirname "$0")/lib.sh"
limactl delete -f "$VM" && echo "deleted $VM"
