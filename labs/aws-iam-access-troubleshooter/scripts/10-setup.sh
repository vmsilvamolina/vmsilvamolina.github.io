#!/usr/bin/env bash
# Track B — personal account. Creates two roles, a boundary, and an SQS queue whose policy denies the caller.
source "$(dirname "$0")/lib.sh"; capture
ACCT=$(acct); P="$LAB_DIR/policies"
TRUST=$(printf '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"AWS":"arn:aws:iam::%s:root"},"Action":"sts:AssumeRole"}]}' "$ACCT")
hdr "boundary policy"
aws iam create-policy $ADMIN --policy-name "$PREFIX-boundary" --policy-document "file://$P/caller-boundary.json" --query Policy.Arn --output text | redact
hdr "role $PREFIX-caller (identity policy + boundary)"
aws iam create-role $ADMIN --role-name "$PREFIX-caller" --assume-role-policy-document "$TRUST" \
  --permissions-boundary "arn:aws:iam::$ACCT:policy/$PREFIX-boundary" --query Role.Arn --output text | redact
aws iam put-role-policy $ADMIN --role-name "$PREFIX-caller" --policy-name caller-identity --policy-document "file://$P/caller-identity.json" && echo "inline policy attached"
hdr "role $PREFIX-reader (GetRequestAuthorizationDetails only)"
aws iam create-role $ADMIN --role-name "$PREFIX-reader" --assume-role-policy-document "$TRUST" --query Role.Arn --output text | redact
aws iam put-role-policy $ADMIN --role-name "$PREFIX-reader" --policy-name reader --policy-document "file://$P/reader.json" && echo "inline policy attached"
hdr "queue $PREFIX-queue (resource policy denies SendMessage to the caller)"
QURL=$(aws sqs create-queue $ADMIN --queue-name "$PREFIX-queue" --query QueueUrl --output text); echo "$QURL" | redact
QPOL=$(jq -cn --arg r "arn:aws:iam::$ACCT:role/$PREFIX-caller" --arg q "arn:aws:sqs:$AWS_REGION:$ACCT:$PREFIX-queue" \
  '{Version:"2012-10-17",Statement:[{Sid:"DenyCallerSend",Effect:"Deny",Principal:{AWS:$r},Action:"sqs:SendMessage",Resource:$q}]}')
aws sqs set-queue-attributes $ADMIN --queue-url "$QURL" --attributes "$(jq -cn --arg p "$QPOL" '{Policy:$p}')" && echo "queue policy set"
cat > "$LAB_DIR/lab.env" <<ENV
ACCT=$ACCT
QURL=$QURL
ACADEMY_PROFILE=${ACADEMY_PROFILE:-academy}
ENV
echo "waiting 20s for IAM propagation"; sleep 20
