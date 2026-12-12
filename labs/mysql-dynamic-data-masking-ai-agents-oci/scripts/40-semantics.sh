#!/usr/bin/env bash
# Policy grammar limits and schema gotchas (admin), CTAS + DEFINER/INVOKER views (fraud), 3-tier (tier2).
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/40-semantics.txt") 2>&1
hdr "Admin: grammar + gotchas"
sql admin "$LAB_DIR/sql/40-semantics-admin.sql"
hdr "Lab grant: fraud_an may create tables/views in support (simulates a privileged DBA)"
q admin "GRANT CREATE, CREATE VIEW, INSERT, DROP, SHOW VIEW ON support.* TO 'fraud_an'@'%'"
hdr "fraud_an: CTAS + views"
sql fraud "$LAB_DIR/sql/41-fraud.sql"
hdr "tier2"
sql tier2 "$LAB_DIR/sql/42-tier2.sql"
