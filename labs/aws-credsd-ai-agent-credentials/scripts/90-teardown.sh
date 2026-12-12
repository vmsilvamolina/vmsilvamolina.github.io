#!/usr/bin/env bash
# Remove lab resources. Keeps IAM Identity Center enabled (empty) and the Organization.
source "$(dirname "$0")/lib.sh"; capture
export PATH="$HOME/.local/bin:$PATH"
ACCT=$(acct); INST=$(instance_arn); IDS=$(idstore)
UID_=$(aws identitystore list-users $ADMIN --identity-store-id "$IDS" --filters AttributePath=UserName,AttributeValue="$LAB_USER" --query 'Users[0].UserId' --output text)
for PS in Developer AgentReadOnly; do
  ARN=$(ps_arn "$PS"); [ -z "$ARN" ] && continue
  hdr "permission set $PS"
  [ "$UID_" != "None" ] && aws sso-admin delete-account-assignment $ADMIN --instance-arn "$INST" --target-id "$ACCT" --target-type AWS_ACCOUNT \
     --permission-set-arn "$ARN" --principal-type USER --principal-id "$UID_" --query 'AccountAssignmentDeletionStatus.Status' --output text
  sleep 15
  aws sso-admin delete-permission-set $ADMIN --instance-arn "$INST" --permission-set-arn "$ARN" && echo "deleted $PS"
done
hdr "user $LAB_USER"
[ "$UID_" != "None" ] && aws identitystore delete-user $ADMIN --identity-store-id "$IDS" --user-id "$UID_" && echo "deleted $LAB_USER"
hdr "bucket $BUCKET"
aws s3 rb $ADMIN "s3://$BUCKET" --force
if [ "${LOCAL:-1}" = 1 ]; then
hdr "local: credsd credentials, profiles, daemon"
creds logout --credential work; creds logout --credential agent-ro
[ -f ~/.aws/config.pre-credsd-lab ] && cp ~/.aws/config.pre-credsd-lab ~/.aws/config && echo "restored ~/.aws/config"
credsd uninstall 2>&1 | tail -3
echo "NOTE: 'credsd uninstall' may leave ~/Library/Application Support/credsd and ~/Applications/Credsd.app; remove if desired."
else echo "LOCAL=0: skipping local credsd/profile cleanup"; fi
hdr "remaining"
aws sso-admin list-permission-sets $ADMIN --instance-arn "$INST" --query 'length(PermissionSets)' --output text | sed 's/^/permission sets: /'
aws iam list-roles $ADMIN --path-prefix /aws-reserved/sso.amazonaws.com/ --query 'length(Roles)' --output text | sed 's/^/SSO roles: /'
