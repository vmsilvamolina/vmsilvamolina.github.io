#!/usr/bin/env bash
# Version, admin grants (MANAGE_DATA_MASKING_POLICY?), smoke policy, OCI-supported functions.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/21-admin-checks.txt") 2>&1
hdr "Admin checks  <-- SCREENSHOT (SHOW GRANTS + smoke test)"
sql admin "$LAB_DIR/sql/21-admin-checks.sql"
hdr "Quick verdicts"
g=$(q admin "SHOW GRANTS")
echo "$g" | grep -q MANAGE_DATA_MASKING_POLICY && pass "admin holds MANAGE_DATA_MASKING_POLICY" || fail "admin lacks MANAGE_DATA_MASKING_POLICY"
echo "$g" | grep -q AUDIT_ADMIN && pass "admin holds AUDIT_ADMIN" || fail "admin lacks AUDIT_ADMIN"
