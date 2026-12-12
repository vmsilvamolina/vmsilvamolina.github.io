#!/usr/bin/env bash
# Track A — can a Learner Lab student read the recorded policies (SCPs, voclabs identity policies, session policy)?
# Output stays in results/ (not committed). Do not publish Academy's policy documents verbatim.
source "$(dirname "$0")/lib.sh"; capture
READER="$ACADEMY"
ID=$(grep '^A1' "$RESULTS/ids.txt" | cut -d'|' -f2)
jq -r '.policies[] | "\(.type)|\(.uri)"' "$RESULTS/details-$ID.json" > "$RESULTS/a1-policies.txt"
while IFS='|' read -r T U; do
  hdr "$T"
  out=$(policy "$ID" "$U")
  echo "uri: $U" | redact
  if jq -e .policyDocument >/dev/null 2>&1 <<<"$out"; then
    jq -c '{statements: (.policyDocument.Statement | length), sids: [.policyDocument.Statement[] | (.Sid // "-") + ":" + .Effect]}' <<<"$out"
    echo "$out" > "$RESULTS/policy-$(basename "$U" | tr ':' '_').json"
  else echo "$out" | head -5; fi
done < "$RESULTS/a1-policies.txt"
