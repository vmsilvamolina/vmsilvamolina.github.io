#!/usr/bin/env bash
# Shared helpers for the IAM Access Troubleshooter lab. Never prints secrets; account IDs are redacted in results.
set -uo pipefail
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS="$LAB_DIR/results"; mkdir -p "$RESULTS"
[ -f "$LAB_DIR/lab.env" ] && source "$LAB_DIR/lab.env"
export AWS_REGION="${AWS_REGION:-us-east-1}" AWS_PAGER=""
ADMIN="--profile ${ADMIN_PROFILE:-personal}"
ACADEMY="--profile ${ACADEMY_PROFILE:-academy}"
PREFIX="${PREFIX:-ats-lab}"
c_hdr=$'\e[1;36m'; c_off=$'\e[0m'
hdr() { printf '\n%s== %s ==%s\n' "$c_hdr" "$*" "$c_off"; }
capture() { local n; n="$(basename "$0" .sh)"; exec > >(tee "$RESULTS/$n.txt") 2>&1; echo "# $n  $(date -u +%FT%TZ)  $(aws --version 2>&1)"; }
redact() { sed -E 's/[0-9]{12}/<acct>/g; s/(ASIA|AKIA)[A-Z0-9]{12,}/\1<redacted>/g; s/o-[a-z0-9]{10,32}/o-<redacted>/g; s:(^|[/"[])r-[a-z0-9]{4,32}:\1r-<redacted>:g; s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/<email>/g; s#(voclabs/)user[0-9]+#\1<student>#g; s/[0-9]{1,3}(\.[0-9]{1,3}){3}/<ip>/g; s/ou-[a-z0-9]{4}-[a-z0-9]{8,32}/ou-<redacted>/g; s/(AROA|AIDA)[A-Z0-9]{12,}/\1<redacted>/g'; }
acct() { aws sts get-caller-identity $ADMIN --query Account --output text; }

# authz_id "<error text>" -> prints the authorization id, or nothing
authz_id() { grep -oiE 'authorization id:? *[a-z0-9]{10,}' <<<"$1" | grep -oE '[a-z0-9]{10,}$' | tail -1; }

# try <label> <cmd...>: runs a command expected to fail, prints the (redacted) error, extracts the id,
# waits for the details to be recorded and dumps them. Uses $CALLER (a --profile or env creds) for the
# denied call and $READER for the troubleshooter calls.
try() {
  local label="$1"; shift
  hdr "$label"
  local out rc id
  out=$("$@" 2>&1); rc=$?
  echo "\$ ${*}" | redact
  echo "rc=$rc"; echo "$out" | redact
  id=$(authz_id "$out")
  if [ -z "$id" ]; then echo ">> NO authorization id in the error"; return 0; fi
  echo ">> authorization id: $id"
  echo "$label|$id" >> "$RESULTS/${IDS_FILE:-ids.txt}"
  details "$id"
}

# details <id>: polls GetRequestAuthorizationDetails (recording is async) and prints checks + policies
details() {
  local id="$1" t0 t out
  t0=$(date +%s)
  for _ in $(seq 1 12); do
    out=$(aws iam-toolbox get-request-authorization-details ${READER:-$ADMIN} --region "$AWS_REGION" --authorization-id "$id" --output json 2>&1) && break
    grep -q ResourceNotFound <<<"$out" || break
    sleep 5
  done
  t=$(( $(date +%s) - t0 ))
  echo ">> details after ${t}s:"
  echo "$out" | redact
  echo "$out" > "$RESULTS/details-$id.json"
}

# policy <id> <uri>: GetRequestAuthorizationPolicy (needs AWS CLI >= 2.40.4)
policy() {
  aws iam-toolbox get-request-authorization-policy ${READER:-$ADMIN} --region "$AWS_REGION" \
    --authorization-id "$1" --policy-uri "$2" --output json 2>&1 | redact
}

# assume <role-name> [session-policy-file]: exports the role's temporary creds into this shell
assume() {
  local extra=(); [ -n "${2:-}" ] && extra=(--policy "file://$2")
  local j; j=$(aws sts assume-role $ADMIN --role-arn "arn:aws:iam::$ACCT:role/$1" --role-session-name "$PREFIX-$(date +%s)" ${extra[@]+"${extra[@]}"} --output json) || return 1
  export AWS_ACCESS_KEY_ID=$(jq -r .Credentials.AccessKeyId <<<"$j") AWS_SECRET_ACCESS_KEY=$(jq -r .Credentials.SecretAccessKey <<<"$j") AWS_SESSION_TOKEN=$(jq -r .Credentials.SessionToken <<<"$j")
}
drop() { unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN; }
