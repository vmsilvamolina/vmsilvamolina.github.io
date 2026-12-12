#!/usr/bin/env bash
# Enterprise Audit filter on agent_ai (post statements verbatim), generate events, read them back.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/60-audit.txt") 2>&1
hdr "Audit filter setup (verbatim)"
sql admin "$LAB_DIR/sql/60-audit-setup.sql"
t0=$(date -u +'%Y-%m-%d %H:%M:%S'); sleep 2
hdr "agent_ai generates events (1 select + 2 denied statements)"
sql agent "$LAB_DIR/sql/61-audit-agent.sql"
sleep 5
hdr "Read with bookmark (post: audit_log_read(audit_log_read_bookmark()))"
sql admin "$LAB_DIR/sql/62-audit-read.sql" | cut -c1-600
hdr "Read since $t0 and filter agent_ai  <-- SCREENSHOT"
q admin "SELECT audit_log_read('{\\\"start\\\":{\\\"timestamp\\\":\\\"$t0\\\"},\\\"max_array_length\\\":200}')" > "$RESULTS/60-audit-events.json"
python3 - "$RESULTS/60-audit-events.json" <<'PY'
import json,sys
raw=open(sys.argv[1]).read().strip()
try: ev=json.loads(raw)
except Exception: print("could not parse:", raw[:500]); sys.exit(0)
n=0
for e in ev or []:
    if not isinstance(e,dict): continue
    acct=e.get("account",{}); 
    if acct.get("user")!="agent_ai": continue
    g=e.get("general_data",{})
    print(e.get("timestamp"), e.get("class"), e.get("event"), acct, "status=",g.get("status"), "|", (g.get("query") or "")[:90]); n+=1
print("agent_ai events:", n)
PY
