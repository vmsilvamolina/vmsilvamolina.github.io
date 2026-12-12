#!/usr/bin/env bash
# Track B — who can see what: policy fetch, a reader without GetRequestAuthorizationPolicy, and the caller itself.
source "$(dirname "$0")/lib.sh"; capture
ID=$(grep '^S2' "$RESULTS/ids-b.txt" | cut -d'|' -f2); [ -z "$ID" ] && { echo "no S2 id; run 20 first"; exit 1; }
hdr "policies recorded for S2 ($ID)"
jq -r '.. | objects | select(has("uri")) | .uri' "$RESULTS/details-$ID.json" 2>/dev/null | sort -u | tee "$RESULTS/s2-uris.txt" | redact
hdr "GetRequestAuthorizationPolicy (admin) for each uri"
while read -r U; do echo "-- $U" | redact; policy "$ID" "$U"; done < "$RESULTS/s2-uris.txt"
hdr "reader role: details allowed, policy not"
assume "$PREFIX-reader" || exit 1; READER="--no-cli-pager"
details "$ID"
U=$(head -1 "$RESULTS/s2-uris.txt"); policy "$ID" "$U"
drop
hdr "caller role reading its own denial"
assume "$PREFIX-caller" || exit 1; READER="--no-cli-pager"
out=$(aws iam-toolbox get-request-authorization-details --authorization-id "$ID" 2>&1); echo "$out" | redact
echo ">> nested id: $(authz_id "$out")"
drop
