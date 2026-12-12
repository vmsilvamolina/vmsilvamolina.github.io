#!/usr/bin/env bash
# Core claims: identity per profile, boundary below the role, same-uid socket access, agent tagging.
source "$(dirname "$0")/lib.sh"; capture
export PATH="$HOME/.local/bin:$PATH"; unset AWS_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
B="$BUCKET"; T="agent-test-$(date +%s).txt"
run(){ printf '$ %s\n' "$*"; "$@" 2>&1 | redact | grep -v ' INFO ' ; echo "(exit ${PIPESTATUS[0]})"; }
hdr "who am I, per profile"
run aws sts get-caller-identity --profile credsd-work --query Arn --output text
run aws sts get-caller-identity --profile credsd-agent --query Arn --output text
hdr "human profile: write allowed by the Developer role"
echo "written by work" > /tmp/credsd-work.txt
run aws s3 cp /tmp/credsd-work.txt "s3://$B/reports/work.txt" --profile credsd-work
hdr "agent profile: read allowed by boundary"
run aws s3 ls "s3://$B/reports/" --profile credsd-agent
run aws s3 cp "s3://$B/reports/seed.txt" - --profile credsd-agent
hdr "agent profile: write allowed by AgentReadOnly role, denied by boundary"
run aws s3 cp /tmp/credsd-work.txt "s3://$B/reports/$T" --profile credsd-agent
hdr "agent profile: ReadOnlyAccess on role, but outside boundary"
run aws iam list-users --profile credsd-agent --max-items 1 --query 'length(Users)'
hdr "per-fetch extra layer (--policy): list-only"
echo '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"s3:ListBucket","Resource":"*"}]}' > /tmp/credsd-listonly.json
eval "$(creds get --credential agent-ro --agentic --policy file:///tmp/credsd-listonly.json --format shell 2>/dev/null)"
run aws s3 ls "s3://$B/reports/"
run aws s3 cp "s3://$B/reports/seed.txt" -
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_CREDENTIAL_EXPIRATION
hdr "the same-uid caveat: this process (an AI agent) asks for the HUMAN credential"
out=$(creds get --credential work --format shell 2>&1 | grep -v ' INFO ')
echo "$out" | sed -E 's/=.*/=<redacted>/'
echo "$out" | grep -q AWS_SECRET_ACCESS_KEY && echo "RESULT: served (no approval needed for reads)" || echo "RESULT: refused"
hdr "session lifetime of served creds"
creds get --credential agent-ro --agentic --format credential-process 2>/dev/null | python3 -c 'import json,sys,datetime as d; e=json.load(sys.stdin)["Expiration"]; x=d.datetime.fromisoformat(e.replace("Z","+00:00")); print("expires in", round((x-d.datetime.now(d.timezone.utc)).total_seconds()/60), "min")'
rm -f /tmp/credsd-work.txt /tmp/credsd-listonly.json
