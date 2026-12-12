#!/usr/bin/env bash
# Apply infra WITHOUT mysql_version, to record which version OCI picks by default.
# VM shape: A1.Flex first; if out of capacity, retry with E2.1.Micro.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/10-deploy.txt") 2>&1
cd "$LAB_DIR/infra"

myip=$(curl -s https://ifconfig.me)
cat > terraform.tfvars <<TFV
tenancy_ocid        = "$TENANCY_OCID"
compartment_id      = "$COMPARTMENT_OCID"
compartment_name    = "$COMPARTMENT_NAME"
region              = "$REGION"
config_file_profile = "$OCI_CLI_PROFILE"
ssh_public_key_path = "$SSH_KEY.pub"
ssh_source_cidr     = "$myip/32"
TFV
[[ -f vm_shape.auto.tfvars ]] || echo 'vm_shape = "VM.Standard.A1.Flex"' > vm_shape.auto.tfvars

hdr "terraform init / apply (mysql_version unset)"
run terraform init -input=false -upgrade >/dev/null
start=$(date +%s)
run terraform apply -auto-approve -input=false 2>&1 | tee "$RESULTS/10-apply.log"; rc=${PIPESTATUS[0]}
if [[ $rc -ne 0 ]]; then
  if grep -q A1 vm_shape.auto.tfvars && grep -q 'Out of host capacity' "$RESULTS/10-apply.log"; then
    note "A1.Flex apply failed (capacity?), retrying with VM.Standard.E2.1.Micro"
    echo 'vm_shape = "VM.Standard.E2.1.Micro"' > vm_shape.auto.tfvars
    run terraform apply -auto-approve -input=false || { fail "infra apply"; exit 1; }
  else
    fail "infra apply"; exit 1
  fi
fi
pass "infra apply in $(( $(date +%s) - start ))s ($(cat vm_shape.auto.tfvars))"

v=$(terraform output -raw mysql_version_assigned)
echo "default mysql_version assigned: $v"
[[ "$v" == 8.4* ]] && pass "claim: default version is 8.4.x (got $v)" || fail "claim: default version is 8.4.x (got $v)"
