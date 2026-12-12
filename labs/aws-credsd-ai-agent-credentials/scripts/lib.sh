#!/usr/bin/env bash
# Shared helpers for the credsd lab. AWS side uses the admin profile `personal`; never prints secrets.
set -uo pipefail
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$LAB_DIR/results"; mkdir -p "$RESULTS"
[ -f "$LAB_DIR/lab.env" ] && source "$LAB_DIR/lab.env"
export AWS_REGION="${AWS_REGION:-us-east-1}"
ADMIN="--profile ${ADMIN_PROFILE:-personal}"
LAB_USER="${LAB_USER:-victor-lab}"
c_hdr=$'\e[1;36m'; c_off=$'\e[0m'
hdr() { printf '\n%s== %s ==%s\n' "$c_hdr" "$*" "$c_off"; }
capture() { local n; n="$(basename "$0" .sh)"; exec > >(tee "$RESULTS/$n.txt") 2>&1; echo "# $n  $(date -u +%FT%TZ)"; }
redact() { sed -E 's/[0-9]{12}/<acct>/g; s/(ASIA|AKIA)[A-Z0-9]{12,}/\1<redacted>/g; s/d-[0-9a-f]{10}/d-<redacted>/g'; }
acct() { aws sts get-caller-identity $ADMIN --query Account --output text; }
instance_arn() { aws sso-admin list-instances $ADMIN --query 'Instances[0].InstanceArn' --output text; }
idstore() { aws sso-admin list-instances $ADMIN --query 'Instances[0].IdentityStoreId' --output text; }
ps_arn() { aws sso-admin list-permission-sets $ADMIN --instance-arn "$(instance_arn)" --query 'PermissionSets' --output text | tr '\t' '\n' | while read -r a; do n=$(aws sso-admin describe-permission-set $ADMIN --instance-arn "$(instance_arn)" --permission-set-arn "$a" --query PermissionSet.Name --output text); [ "$n" = "$1" ] && echo "$a"; done; }
