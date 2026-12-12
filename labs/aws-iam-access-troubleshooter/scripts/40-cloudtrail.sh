#!/usr/bin/env bash
# Track B — is the authorization id in CloudTrail? (management events; allow ~5-15 min after 20-scenarios)
source "$(dirname "$0")/lib.sh"; capture
for EV in CreateQueue DeleteQueue ListRoles; do
  hdr "CloudTrail $EV"
  aws cloudtrail lookup-events $ADMIN --lookup-attributes AttributeKey=EventName,AttributeValue=$EV --max-results 5 \
    --query 'Events[].CloudTrailEvent' --output json | jq -r '.[] | fromjson | select(.errorCode != null) | {eventTime, errorCode, errorMessage, userIdentity: .userIdentity.arn}' | redact
done
