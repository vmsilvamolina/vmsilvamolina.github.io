#!/usr/bin/env bash
# Start EE server + client, install the policy component and masking functions exactly as the post says.
source "$(dirname "$0")/ee-lib.sh"
: > "$RESULTS/summary.txt"
exec > >(tee "$RESULTS/ee-10-setup.txt") 2>&1
[[ -f "$KEYS/ee_root.pwd" ]] || openssl rand -hex 12 | sed 's/^/Root-/;s/$/#A1/' > "$KEYS/ee_root.pwd"
[[ -f "$KEYS/passwords.env" ]] || { echo "TIER2_PWD='T2-$(openssl rand -hex 8)-x#A'"; echo "FRAUD_PWD='Fr-$(openssl rand -hex 8)-x#A'"; } > "$KEYS/passwords.env"
[[ -f "$KEYS/ee_agent.pwd" ]] || echo "Ag-$(openssl rand -hex 8)-x#A" > "$KEYS/ee_agent.pwd"
ROOT=$(cat "$KEYS/ee_root.pwd"); AGENT=$(cat "$KEYS/ee_agent.pwd"); source "$KEYS/passwords.env"

hdr "Containers"
docker network inspect ddmnet >/dev/null 2>&1 || docker network create --subnet 10.0.2.0/24 ddmnet
docker inspect ddm-ee >/dev/null 2>&1 || docker run -d --name ddm-ee --network ddmnet --ip 10.0.2.10 \
  -e MYSQL_ROOT_PASSWORD="$ROOT" -e MYSQL_ROOT_HOST=% "$IMG" >/dev/null
docker rm -f ddm-client >/dev/null 2>&1
docker run -d --name ddm-client --network ddmnet --ip 10.0.2.132 --entrypoint sleep "$IMG" infinity >/dev/null
for i in $(seq 1 60); do docker exec ddm-ee mysqladmin -uroot -p"$ROOT" ping 2>/dev/null | grep -q alive && break; sleep 3; done

cnf() { printf '[client]\nhost=10.0.2.10\nuser=%s\npassword="%s"\nssl-mode=%s\n' "$1" "$2" "${3:-REQUIRED}"; }
docker exec ddm-client mkdir -p /ddm
cnf root      "$ROOT"      | docker exec -i ddm-client sh -c 'cat > /ddm/admin.cnf'
cnf agent_ai  "$AGENT"     | docker exec -i ddm-client sh -c 'cat > /ddm/agent.cnf'
cnf tier2_rep "$TIER2_PWD" | docker exec -i ddm-client sh -c 'cat > /ddm/tier2.cnf'
cnf fraud_an  "$FRAUD_PWD" | docker exec -i ddm-client sh -c 'cat > /ddm/fraud.cnf'
cnf agent_ai  "$AGENT" DISABLED | docker exec -i ddm-client sh -c 'cat > /ddm/agent_notls.cnf'
q admin "SELECT VERSION(), @@version_comment, CURRENT_USER()"

hdr "Install components (post: install_component_object_policy.sql + masking_functions_install.sql)"
for f in install_component_object_policy.sql masking_functions_install.sql audit_log_filter_linux_install.sql install_component_firewall.sql; do
  p=$(docker exec ddm-ee sh -c "ls /usr/share/mysql*/$f" | head -1)
  echo "--- $f"; docker exec ddm-ee sh -c "mysql -uroot -p'$ROOT' -D mysql < $p" 2>&1 | grep -v 'Using a password'
done
q admin "SELECT component_urn FROM mysql.component"
q admin "SHOW GRANTS" | tr ',' '\n' | grep -iE 'MASK|AUDIT|FIREWALL' || note "root has no MASK/AUDIT/FIREWALL dynamic privs after component install"
