#!/usr/bin/env bash
# Phase 2 run: same SQL as phase 1, against EE 9.7 with real masking policies.
source "$(dirname "$0")/ee-lib.sh"
AGENT=$(cat "$KEYS/ee_agent.pwd"); source "$KEYS/passwords.env"
step() { local name="$1"; shift; exec > >(tee "$RESULTS/$name.txt") 2>&1; "$@"; }
red() { sed -e "s|$AGENT|<agent-pwd>|g" -e "s|$TIER2_PWD|<pwd>|g" -e "s|$FRAUD_PWD|<pwd>|g"; }

s21() { hdr "Admin checks  <-- SCREENSHOT"; sql admin "$LAB_DIR/sql/21-admin-checks.sql"; }
s30() {
  sed -e "s|@AGENT_PWD@|$AGENT|" -e "s|@TIER2_PWD@|$TIER2_PWD|" -e "s|@FRAUD_PWD@|$FRAUD_PWD|" "$LAB_DIR/sql/30-schema.sql" > "$KEYS/ee-30.sql"
  hdr "Post schema, verbatim"; sql admin "$KEYS/ee-30.sql" | red
  hdr "Seed"; sql admin "$LAB_DIR/sql/32-seed.sql"
  hdr "Personas  <-- SCREENSHOT"; for p in agent tier2 fraud admin; do echo "--- $p"; sql "$p" "$LAB_DIR/sql/31-personas.sql"; done
}
s40() {
  hdr "Admin: grammar + gotchas"; sql admin "$LAB_DIR/sql/40-semantics-admin.sql"
  q admin "GRANT CREATE, CREATE VIEW, INSERT, DROP, SHOW VIEW ON support.* TO 'fraud_an'@'%'"
  hdr "fraud_an: CTAS + views"; sql fraud "$LAB_DIR/sql/41-fraud.sql"
  hdr "tier2"; sql tier2 "$LAB_DIR/sql/42-tier2.sql"
}
s50() {
  hdr "agent_ai off-script queries  <-- SCREENSHOT"; sql agent "$LAB_DIR/sql/50-agent-attacks.sql"
  hdr "agent_ai without TLS"; q agent_notls "SELECT 1"
}
s60() {
  hdr "Audit"; sql admin "$LAB_DIR/sql/60-audit-setup.sql"
  t0=$(docker exec ddm-ee date -u +'%Y-%m-%d %H:%M:%S'); sleep 2
  sed 's/support_ai.customers/support.customers/' "$LAB_DIR/sql/61-audit-agent.sql" > "$KEYS/ee-61.sql"; sql agent "$KEYS/ee-61.sql"; sleep 3
  q admin "SELECT audit_log_read('{\"start\":{\"timestamp\":\"$t0\"},\"max_array_length\":200}')" > "$RESULTS/60-events.json"
  python3 -c '
import json,sys
ev=json.loads(open(sys.argv[1]).read())
for e in ev or []:
  if isinstance(e,dict) and e.get("account",{}).get("user")=="agent_ai":
    g=e.get("general_data",{}); print(e.get("timestamp"),e.get("class"),e.get("event"),"status=",g.get("status"),"|",(g.get("query") or "")[:90])' "$RESULTS/60-events.json"
}
for s in ${STEPS:-s21 s30 s40 s50 s60}; do ( step "$s" "$s" ); done
