#!/usr/bin/env bash
# Move the VM from app-nsg to ssh-only-nsg: db-nsg must refuse it before MySQL gets a say. Then restore.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/80-network.txt") 2>&1
IID=$(tfo instance_id); APP=$(tfo app_nsg_id); SSHONLY=$(tfo ssh_only_nsg_id); DB=$(tfo db_private_ip)
VNIC=$(oci compute vnic-attachment list --compartment-id "$COMPARTMENT_OCID" --instance-id "$IID" --query 'data[0]."vnic-id"' --raw-output)
hdr "Baseline (in app-nsg)"
vm "timeout 15 bash -c '</dev/tcp/$DB/3306' && echo TCP_OPEN || echo TCP_BLOCKED"
hdr "Swap VNIC to ssh-only-nsg"
run oci network vnic update --vnic-id "$VNIC" --nsg-ids "[\"$SSHONLY\"]" --force >/dev/null; sleep 20
o=$(vm "timeout 15 bash -c '</dev/tcp/$DB/3306' && echo TCP_OPEN || echo TCP_BLOCKED; timeout 20 mysql --defaults-extra-file=.ddm/agent.cnf --connect-timeout=10 -e 'SELECT 1' 2>&1")
echo "$o"
[[ "$o" == *TCP_BLOCKED* ]] && pass "outside app-nsg: TCP 3306 blocked by db-nsg" || fail "outside app-nsg: 3306 reachable"
hdr "Restore app-nsg"
run oci network vnic update --vnic-id "$VNIC" --nsg-ids "[\"$APP\"]" --force >/dev/null; sleep 20
vm "timeout 15 bash -c '</dev/tcp/$DB/3306' && echo TCP_OPEN || echo TCP_BLOCKED"
