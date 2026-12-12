#!/usr/bin/env bash
# Upgrade the DB system to TARGET_VERSION (9.7.x) in place.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/11-upgrade.txt") 2>&1
cd "$LAB_DIR/infra"
cur=$(terraform output -raw mysql_version_assigned)
hdr "Upgrade $cur -> $TARGET_VERSION"
[[ "$cur" == "$TARGET_VERSION" ]] && { pass "already $TARGET_VERSION"; exit 0; }
echo "mysql_version = \"$TARGET_VERSION\"" > version.auto.tfvars
start=$(date +%s)
if run terraform apply -auto-approve -input=false; then
  pass "in-place upgrade $cur -> $(terraform output -raw mysql_version_assigned) in $(( $(date +%s) - start ))s"
else
  fail "in-place upgrade $cur -> $TARGET_VERSION"
fi
