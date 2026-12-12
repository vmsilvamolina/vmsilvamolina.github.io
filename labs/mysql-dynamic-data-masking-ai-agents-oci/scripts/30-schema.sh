#!/usr/bin/env bash
# Post schema verbatim, lab persona users, seed data, then the persona comparison.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/30-schema.txt") 2>&1
source "$KEYS/passwords.env"
AGENT_PWD=$(tfo agent_password)
sed -e "s|@AGENT_PWD@|$AGENT_PWD|" -e "s|@TIER2_PWD@|$TIER2_PWD|" -e "s|@FRAUD_PWD@|$FRAUD_PWD|" \
    "$LAB_DIR/sql/30-schema.sql" > "$KEYS/30-schema.rendered.sql"

hdr "Post schema, verbatim"
sql admin "$KEYS/30-schema.rendered.sql" | sed -e "s|$AGENT_PWD|<agent-pwd>|g" -e "s|$TIER2_PWD|<pwd>|g" -e "s|$FRAUD_PWD|<pwd>|g"
hdr "Seed"
sql admin "$LAB_DIR/sql/32-seed.sql"

hdr "Personas  <-- SCREENSHOT (3 sessions side by side)"
for p in agent tier2 fraud admin; do echo "--- $p"; sql "$p" "$LAB_DIR/sql/31-personas.sql"; done
