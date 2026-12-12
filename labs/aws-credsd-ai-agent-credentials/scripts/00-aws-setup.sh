#!/usr/bin/env bash
# Bucket + two permission sets (Developer, AgentReadOnly). Idempotent. User assignment happens in 05 once victor-lab exists.
source "$(dirname "$0")/lib.sh"; capture
ACCT=$(acct); INST=$(instance_arn)
if [ -z "${BUCKET:-}" ]; then BUCKET="credsd-lab-$(openssl rand -hex 4)"; echo "BUCKET=$BUCKET" >> "$LAB_DIR/lab.env"; fi
hdr "S3 bucket $BUCKET"
aws s3api head-bucket $ADMIN --bucket "$BUCKET" 2>/dev/null || aws s3api create-bucket $ADMIN --bucket "$BUCKET" >/dev/null
aws s3api put-public-access-block $ADMIN --bucket "$BUCKET" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
echo "seed object from the credsd lab" | aws s3 cp $ADMIN - "s3://$BUCKET/reports/seed.txt" >/dev/null && echo "seeded s3://$BUCKET/reports/seed.txt"

# Role permissions (what the role CAN do). The agent boundary will narrow AgentReadOnly further.
for PS in Developer AgentReadOnly; do
  sed "s/__BUCKET__/$BUCKET/g" "$LAB_DIR/policies/permset-inline.json" > "$RESULTS/.inline-$PS.json"
  hdr "permission set $PS"
  ARN=$(ps_arn "$PS")
  if [ -z "$ARN" ]; then
    ARN=$(aws sso-admin create-permission-set $ADMIN --instance-arn "$INST" --name "$PS" --session-duration PT1H \
      --description "credsd lab $PS" --query PermissionSet.PermissionSetArn --output text)
    aws sso-admin attach-managed-policy-to-permission-set $ADMIN --instance-arn "$INST" --permission-set-arn "$ARN" \
      --managed-policy-arn arn:aws:iam::aws:policy/ReadOnlyAccess
  fi
  aws sso-admin put-inline-policy-to-permission-set $ADMIN --instance-arn "$INST" --permission-set-arn "$ARN" \
    --inline-policy "file://$RESULTS/.inline-$PS.json"
  echo "$PS ready"
done
aws sso-admin list-permission-sets $ADMIN --instance-arn "$INST" --query 'length(PermissionSets)' --output text | sed 's/^/permission sets: /'
