#!/usr/bin/env bash
# Remove every Track B and Track C resource.
source "$(dirname "$0")/lib.sh"; capture
ACCT=$(acct)
for R in caller reader; do
  for PN in $(aws iam list-role-policies $ADMIN --role-name "$PREFIX-$R" --query PolicyNames --output text 2>/dev/null); do
    aws iam delete-role-policy $ADMIN --role-name "$PREFIX-$R" --policy-name "$PN"; done
  aws iam delete-role $ADMIN --role-name "$PREFIX-$R" && echo "deleted role $PREFIX-$R"
done
aws iam delete-policy $ADMIN --policy-arn "arn:aws:iam::$ACCT:policy/$PREFIX-boundary" && echo "deleted boundary"
Q=$(aws sqs get-queue-url $ADMIN --queue-name "$PREFIX-queue" --query QueueUrl --output text 2>/dev/null) && aws sqs delete-queue $ADMIN --queue-url "$Q" && echo "deleted queue"
S="$PREFIX-student"
for n in base guardrails; do aws iam detach-role-policy $ADMIN --role-name "$S" --policy-arn "arn:aws:iam::$ACCT:policy/$S-$n" 2>/dev/null; done
aws iam delete-role $ADMIN --role-name "$S" && echo "deleted role $S"
for n in base guardrails boundary; do aws iam delete-policy $ADMIN --policy-arn "arn:aws:iam::$ACCT:policy/$S-$n" && echo "deleted $S-$n"; done
hdr "remaining"
aws iam list-roles $ADMIN --query "Roles[?starts_with(RoleName,'$PREFIX')].RoleName" --output text
aws sqs list-queues $ADMIN --queue-name-prefix "$PREFIX" --output text
aws iam list-policies $ADMIN --scope Local --query "Policies[?starts_with(PolicyName,'$PREFIX')].PolicyName" --output text
