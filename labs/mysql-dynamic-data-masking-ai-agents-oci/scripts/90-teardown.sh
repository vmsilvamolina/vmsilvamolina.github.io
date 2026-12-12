#!/usr/bin/env bash
# Destroy everything. Vault + key go to PENDING_DELETION (min 7 days). Compartment kept.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/90-teardown.txt") 2>&1
cd "$LAB_DIR/infra"
run terraform destroy -auto-approve -input=false && pass "infra destroyed" || fail "infra destroy"
rm -rf "$KEYS"
echo "Vault/key PENDING_DELETION. Delete compartment $COMPARTMENT_NAME after the vault is gone."
