#!/usr/bin/env bash
# Track C: rebuild the Academy pattern in the personal account (minus SCPs: this account is the org
# management account, where SCPs do not apply). A "student" role is explicitly denied every policy-read
# API, then reads its own policies anyway through GetRequestAuthorizationPolicy.
source "$(dirname "$0")/lib.sh"; capture
export IDS_FILE=ids-c.txt
P="$LAB_DIR/policies"; R="$PREFIX-student"

hdr "setup (admin)"
for n in base guardrails boundary; do
  aws iam create-policy $ADMIN --policy-name "$R-$n" --policy-document "file://$P/student-$n.json" --query Policy.Arn --output text 2>&1 | redact
done
aws iam create-role $ADMIN --role-name "$R" --max-session-duration 3600 \
  --permissions-boundary "arn:aws:iam::$ACCT:policy/$R-boundary" \
  --assume-role-policy-document "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"AWS\":\"arn:aws:iam::$ACCT:root\"},\"Action\":\"sts:AssumeRole\"}]}" \
  --query Role.Arn --output text 2>&1 | redact
for n in base guardrails; do aws iam attach-role-policy $ADMIN --role-name "$R" --policy-arn "arn:aws:iam::$ACCT:policy/$R-$n"; done
sleep 12

assume "$R" "$P/student-session.json" || exit 1
export READER=" "   # troubleshooter calls run as the student too
aws sts get-caller-identity --query Arn --output text | redact

hdr "C0 student: what is attached to me? (allowed)"
aws iam list-attached-role-policies --role-name "$R" --output json | redact

hdr "C1 student: read my own policy directly (explicitly denied)"
out=$(aws iam get-policy-version --policy-arn "arn:aws:iam::$ACCT:policy/$R-guardrails" --version-id v1 2>&1); echo "$out" | redact
id0=$(authz_id "$out"); [ -n "$id0" ] && echo "C1 get-policy-version|$id0" >> "$RESULTS/$IDS_FILE" && details "$id0"

try "C2 student: iam create-user (implicit deny)" aws iam create-user --user-name "$PREFIX-nope"

id=$(grep '^C2' "$RESULTS/$IDS_FILE" | tail -1 | cut -d'|' -f2)
hdr "C3 student: read every policy in the C2 record via the troubleshooter"
for uri in $(jq -r '.policies[].uri' "$RESULTS/details-$id.json"); do
  echo "--- $uri" | redact; policy "$id" "$uri" | tee "$RESULTS/policy-c-$(echo "$uri" | tr -c 'a-zA-Z0-9-' _).json"
done
drop
