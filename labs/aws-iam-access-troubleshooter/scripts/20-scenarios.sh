#!/usr/bin/env bash
# Track B — one denial per policy type, each with a known cause. Details are read with the admin profile.
source "$(dirname "$0")/lib.sh"; capture
export IDS_FILE=ids-b.txt; : > "$RESULTS/$IDS_FILE"; READER="$ADMIN"
assume "$PREFIX-caller" || exit 1
hdr "caller identity"; aws sts get-caller-identity --output json | redact
try "S1 implicit deny (identity has no allow)"     aws sqs create-queue --queue-name "$PREFIX-other"
try "S2 explicit deny (identity policy)"           aws sqs delete-queue --queue-url "$QURL"
try "S3 implicit deny (permissions boundary)"      aws iam list-roles --max-items 1
try "S4 explicit deny (SQS resource policy)"       aws sqs send-message --queue-url "$QURL" --message-body hi
try "S6 control: S3 (not in supported list)"       aws s3api list-buckets
drop
assume "$PREFIX-caller" "$LAB_DIR/policies/session-readonly.json" || exit 1
try "S5 implicit deny (session policy)"            aws sqs receive-message --queue-url "$QURL"
drop
hdr "summary"; cat "$RESULTS/$IDS_FILE"
