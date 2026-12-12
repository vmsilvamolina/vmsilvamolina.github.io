#!/usr/bin/env bash
# Track A — the same policies through the regular read APIs (expected: denied for a student).
source "$(dirname "$0")/lib.sh"; capture
A=$(aws sts get-caller-identity $ACADEMY --query Account --output text)
ID=$(grep '^A1' "$RESULTS/ids.txt" | cut -d'|' -f2)
P=$(jq -r '.policies[]|select(.type=="SERVICE_CONTROL_POLICY")|.uri' "$RESULTS/details-$ID.json" | head -1 | awk -F/ '{print $NF}')
hdr "iam get-policy-version Pvoclabs1";        aws iam get-policy-version $ACADEMY --policy-arn "arn:aws:iam::$A:policy/Pvoclabs1" --version-id v1 --query PolicyVersion.VersionId 2>&1 | redact
hdr "iam list-attached-role-policies voclabs"; aws iam list-attached-role-policies $ACADEMY --role-name voclabs --query 'AttachedPolicies[].PolicyName' 2>&1 | redact
hdr "organizations describe-policy";           aws organizations describe-policy $ACADEMY --policy-id "$P" --query Policy.PolicySummary.Name 2>&1 | redact
hdr "organizations list-policies-for-target";  aws organizations list-policies-for-target $ACADEMY --target-id "$A" --filter SERVICE_CONTROL_POLICY --query 'Policies[].Id' 2>&1 | redact
