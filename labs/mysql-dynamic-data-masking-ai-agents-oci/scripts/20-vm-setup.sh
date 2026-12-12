#!/usr/bin/env bash
# Wait for the VM, fetch the server CA, write per-persona client configs on the VM.
source "$(dirname "$0")/lib.sh"
exec > >(tee "$RESULTS/20-vm-setup.txt") 2>&1
DB=$(tfo db_private_ip)

hdr "Wait for VM + cloud-init"
for i in $(seq 1 60); do vm test -f /var/log/ddm-setup.done && break; sleep 10; done
vm test -f /var/log/ddm-setup.done && pass "VM ready" || { fail "VM setup not done"; vm sudo tail -20 /var/log/ddm-setup.log; exit 1; }
vm 'mysql --version; python3 --version; python3 -c "import mysql.connector,oci;print(\"connector\",mysql.connector.__version__,\"oci\",oci.__version__)"; hostname -I'

hdr "Persona passwords (local keys/, gitignored)"
if [[ ! -f "$KEYS/passwords.env" ]]; then
  { echo "TIER2_PWD='T2-$(openssl rand -hex 8)-x#A'"; echo "FRAUD_PWD='Fr-$(openssl rand -hex 8)-x#A'"; } > "$KEYS/passwords.env"
fi
source "$KEYS/passwords.env"
ADMIN_PWD=$(tfo admin_password); AGENT_PWD=$(tfo agent_password)

cnf() { printf '[client]\nhost=%s\nuser=%s\npassword="%s"\nssl-mode=%s\n%s' "$DB" "$1" "$2" "${3:-REQUIRED}" "${4:-}"; }
vm 'mkdir -p ~/.ddm && chmod 700 ~/.ddm'
cnf admin     "$ADMIN_PWD" | vm 'cat > ~/.ddm/admin.cnf'
cnf agent_ai  "$AGENT_PWD" | vm 'cat > ~/.ddm/agent.cnf'
cnf tier2_rep "$TIER2_PWD" | vm 'cat > ~/.ddm/tier2.cnf'
cnf fraud_an  "$FRAUD_PWD" | vm 'cat > ~/.ddm/fraud.cnf'
cnf agent_ai  "$AGENT_PWD" DISABLED | vm 'cat > ~/.ddm/agent_notls.cnf'
cnf admin     "$ADMIN_PWD" DISABLED | vm 'cat > ~/.ddm/admin_notls.cnf'
vm 'chmod 600 ~/.ddm/*.cnf'

hdr "Admin connectivity"
q admin "SELECT VERSION(), @@version_comment, CURRENT_USER()" && pass "admin connects over TLS" || fail "admin connect"

hdr "Server certificate (post uses ssl_ca + VERIFY_IDENTITY)"
vm "openssl s_client -starttls mysql -connect $DB:3306 -showcerts </dev/null 2>/dev/null | awk '/BEGIN CERT/,/END CERT/' > ~/.ddm/chain.pem; \
    openssl x509 -in ~/.ddm/chain.pem -noout -subject -issuer -ext subjectAltName 2>&1; grep -c 'BEGIN CERT' ~/.ddm/chain.pem"
