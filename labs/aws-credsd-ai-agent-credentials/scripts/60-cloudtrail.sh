#!/usr/bin/env bash
# What AWS records: GetScopedCredentials issuance and the agent's denied PutObject (Event history, no trail needed).
source "$(dirname "$0")/lib.sh"; capture
hdr "GetScopedCredentials events (last 2h)"
aws cloudtrail lookup-events $ADMIN --lookup-attributes AttributeKey=EventName,AttributeValue=GetScopedCredentials \
  --start-time "$(date -u -v-2H +%FT%TZ)" --max-results 20 --query 'Events[].CloudTrailEvent' --output json \
| python3 -c '
import json,sys
for raw in json.load(sys.stdin):
    e=json.loads(raw); ui=e.get("userIdentity",{}); rp=e.get("requestParameters") or {}; re=e.get("responseElements") or {}
    pol=rp.get("policy",""); 
    print(e["eventTime"], ui.get("arn","").split("/")[-2] if "/" in ui.get("arn","") else ui.get("arn"),
          "| policy:", (pol[:70]+"...") if pol else "-", "| err:", e.get("errorCode","-"),
          "| layers:", re.get("scopedPoliciesCount", re.get("ScopedPoliciesCount","?")))
' | redact
hdr "denied calls by the agent role"
for ev in PutObject ListUsers; do
aws cloudtrail lookup-events $ADMIN --lookup-attributes AttributeKey=EventName,AttributeValue=$ev \
  --start-time "$(date -u -v-2H +%FT%TZ)" --max-results 10 --query 'Events[].CloudTrailEvent' --output json \
| python3 -c '
import json,sys
for raw in json.load(sys.stdin):
    e=json.loads(raw); ui=e.get("userIdentity",{})
    print(e["eventTime"], e["eventName"], (ui.get("arn","").split("/")[-2]), "| accessKeyId:", ui.get("accessKeyId","")[:4]+"…", "| err:", e.get("errorCode","-"))
' | redact
done
echo "(S3 data events like PutObject only appear with a trail + data events; IAM management events appear in Event history)"
