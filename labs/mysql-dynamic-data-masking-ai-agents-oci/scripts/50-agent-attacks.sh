#!/usr/bin/env bash
# Off-script queries as agent_ai + TLS / account checks.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/50-agent-attacks.txt") 2>&1
hdr "agent_ai off-script queries  <-- SCREENSHOT (SET ROLE / ALTER / DROP denied, SELECT * masked)"
sql agent "$LAB_DIR/sql/${ATTACK_SQL:-51-agent-attacks-hw.sql}"

hdr "TLS: agent_ai with --ssl-mode=DISABLED (REQUIRE SSL)"
o=$(q agent_notls "SELECT 1"); echo "$o"
[[ "$o" == *ERROR* ]] && pass "agent_ai refused without TLS" || fail "agent_ai connected without TLS"
hdr "TLS: admin with --ssl-mode=DISABLED (server-wide require_secure_transport?)"
q admin_notls "SELECT 1"

hdr "TLS verification modes against the HeatWave cert"
for m in VERIFY_CA VERIFY_IDENTITY; do
  o=$(vm "mysql --defaults-extra-file=.ddm/agent.cnf --ssl-mode=$m --ssl-ca=.ddm/chain.pem -N -e 'SELECT 1' 2>&1"); echo "$m: $o"
done

hdr "Account definition"
q admin "SHOW CREATE USER 'agent_ai'@'10.0.2.%'"
q admin "SELECT user,host,max_questions,max_user_connections,ssl_type FROM mysql.user WHERE user='agent_ai'"
