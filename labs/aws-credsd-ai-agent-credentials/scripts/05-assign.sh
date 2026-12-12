#!/usr/bin/env bash
# Assign victor-lab (created in the console) to both permission sets on this account.
source "$(dirname "$0")/lib.sh"; capture
ACCT=$(acct); INST=$(instance_arn); IDS=$(idstore)
UID_=$(aws identitystore list-users $ADMIN --identity-store-id "$IDS" --filters AttributePath=UserName,AttributeValue="$LAB_USER" --query 'Users[0].UserId' --output text)
[ "$UID_" = "None" ] && { echo "user $LAB_USER not found: create it in the console first"; exit 1; }
for PS in Developer AgentReadOnly; do
  ARN=$(ps_arn "$PS")
  aws sso-admin create-account-assignment $ADMIN --instance-arn "$INST" --target-id "$ACCT" --target-type AWS_ACCOUNT \
    --permission-set-arn "$ARN" --principal-type USER --principal-id "$UID_" --query 'AccountAssignmentCreationStatus.Status' --output text | sed "s/^/$PS: /"
done
sleep 20
for PS in Developer AgentReadOnly; do
  aws sso-admin list-account-assignments $ADMIN --instance-arn "$INST" --account-id "$ACCT" --permission-set-arn "$(ps_arn "$PS")" \
    --query 'length(AccountAssignments)' --output text | sed "s/^/$PS assignments: /"
done
echo "roles provisioned:"; aws iam list-roles $ADMIN --path-prefix /aws-reserved/sso.amazonaws.com/ --query 'Roles[].RoleName' --output text | tr '\t' '\n' | sed -E 's/_[0-9a-f]{16}$/_<hash>/'
