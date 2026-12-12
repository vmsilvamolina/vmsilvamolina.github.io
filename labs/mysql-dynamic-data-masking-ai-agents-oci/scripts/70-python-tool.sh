#!/usr/bin/env bash
# Run the post's Python tool on the VM: instance principal -> Vault secret -> TLS connect as agent_ai.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/70-python-tool.txt") 2>&1
WAIT="${POLICY_WAIT:-0}"
hdr "Copy tool + CA bundle to the paths the post uses"
vm 'mkdir -p ~/app'
for f in run_sql.py test_tool.py; do vm "cat > ~/app/$f" < "$LAB_DIR/app/$f"; done
vm 'sudo cp ~/.ddm/chain.pem /etc/ssl/heatwave-ca.pem && sudo chmod 644 /etc/ssl/heatwave-ca.pem'
[[ "$WAIT" -gt 0 ]] && { echo "waiting ${WAIT}s for IAM"; sleep "$WAIT"; }
ENVS="AGENT_DB_SECRET_OCID=$(tfo agent_secret_id) DECOY_SECRET_OCID=$(tfo decoy_secret_id) DB_PRIVATE_IP=$(tfo db_private_ip) DB_SCHEMA=support_ai"
hdr "Run as written in the post (ssl_verify_identity=True)"
vm "cd ~/app && $ENVS python3 test_tool.py 2>&1" | head -8
hdr "Run with VERIFY_CA only (ssl_verify_identity=False)  <-- SCREENSHOT"
vm "cd ~/app && $ENVS VERIFY_IDENTITY=0 python3 test_tool.py 2>&1"
exit 0
vm "cd ~/app && AGENT_DB_SECRET_OCID=$(tfo agent_secret_id) DECOY_SECRET_OCID=$(tfo decoy_secret_id) DB_PRIVATE_IP=$(tfo db_private_ip) python3 test_tool.py 2>&1"
