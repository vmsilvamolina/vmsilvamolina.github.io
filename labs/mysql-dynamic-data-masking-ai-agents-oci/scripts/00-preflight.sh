#!/usr/bin/env bash
# Versions offered in the region, Always Free MySQL availability, compartment.
source "$(dirname "$0")/lib.sh"
: > "$RESULTS/summary.txt"
exec > >(tee "$RESULTS/00-preflight.txt") 2>&1

hdr "Tools"
run terraform version | head -1
run oci --version
[[ -f "$SSH_KEY" && -f "$SSH_KEY.pub" ]] && pass "ssh key $SSH_KEY" || { fail "ssh key $SSH_KEY(.pub) missing"; exit 1; }

hdr "Claim: HeatWave offers 26.7.0 / 9.7.2 / 8.4.11"
oci mysql version list --compartment-id "$TENANCY_OCID" --region "$REGION" \
  --query 'data[].{family:"version-family",versions:join(`, `, versions[].version)}' --output table

hdr "MySQL.Free availability"
AD=$(oci iam availability-domain list --compartment-id "$TENANCY_OCID" --region "$REGION" --query 'data[0].name' --raw-output)
oci limits resource-availability get --service-name mysql --limit-name mysql-free-count \
  --compartment-id "$TENANCY_OCID" --region "$REGION" --availability-domain "$AD" --query data --output table
avail=$(oci limits resource-availability get --service-name mysql --limit-name mysql-free-count \
  --compartment-id "$TENANCY_OCID" --region "$REGION" --availability-domain "$AD" --query 'data.available' --raw-output)
[[ "$avail" -ge 1 ]] && pass "MySQL.Free available ($avail)" || note "MySQL.Free in use: set mysql_shape=MySQL.2 (billed)"

hdr "Compartment $COMPARTMENT_NAME"
cid=$(oci iam compartment list --compartment-id "$TENANCY_OCID" --name "$COMPARTMENT_NAME" \
      --lifecycle-state ACTIVE --query 'data[0].id' --raw-output 2>/dev/null)
if [[ -z "$cid" || "$cid" == "None" ]]; then
  cid=$(run oci iam compartment create --compartment-id "$TENANCY_OCID" --name "$COMPARTMENT_NAME" \
        --description "MySQL DDM lab" --wait-for-state ACTIVE --query 'data.id' --raw-output)
  echo "created $cid"; sleep 30
fi
set_env COMPARTMENT_OCID "$cid"
pass "compartment $COMPARTMENT_NAME = $cid"
