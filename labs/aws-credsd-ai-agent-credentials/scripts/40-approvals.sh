#!/usr/bin/env bash
# Mutations an agent might try: widen its own boundary, drop it, delete the human credential, hand-edit config. All should park for approval.
source "$(dirname "$0")/lib.sh"; capture
export PATH="$HOME/.local/bin:$PATH"
D="$HOME/Library/Application Support/credsd"
run(){ printf '$ %s\n' "$*"; timeout 20 "$@" 2>&1 | grep -v ' INFO ' | redact; echo "(exit ${PIPESTATUS[0]})"; }
echo '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"*","Resource":"*"}]}' > /tmp/credsd-wide.json
hdr "agent tries to widen its own boundary"
run creds boundary set --credential agent-ro --policy file:///tmp/credsd-wide.json
hdr "agent tries to drop its boundary"
run creds boundary unset --credential agent-ro
hdr "agent tries to delete the human credential"
run creds remove --credential work
hdr "pending requests"
run creds request list
hdr "boundary unchanged?"
creds boundary show --credential agent-ro 2>&1 | grep -E 'sha256|Action' -A2 | head -6
hdr "withdraw all pending requests (nothing approved)"
for id in $(creds request list 2>/dev/null | grep -oE '\b[0-9a-f]{8,}\b|\breq[-_][A-Za-z0-9]+' | sort -u); do run creds request withdraw "$id"; done
run creds request list
hdr "agent hand-edits credentials.toml (drift)"
cp "$D/callers/501/credentials.toml" /tmp/credsd-toml.bak
sed -i '' 's/role_name = "AgentReadOnly"/role_name = "Developer"/' "$D/callers/501/credentials.toml"
grep -n 'role_name' "$D/callers/501/credentials.toml"
run aws sts get-caller-identity --profile credsd-agent --query Arn --output text
cp /tmp/credsd-toml.bak "$D/callers/501/credentials.toml"
run aws sts get-caller-identity --profile credsd-agent --query Arn --output text
hdr "where the secrets live"
find "$D/callers" -type f | sed "s#$D/##"
grep -c -iE 'secret|token|AKIA|ASIA' "$D/callers/501/credentials.toml" | sed 's/^/secret-looking strings in credentials.toml: /'
rm -f /tmp/credsd-wide.json /tmp/credsd-toml.bak
