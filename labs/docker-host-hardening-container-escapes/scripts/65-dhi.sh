#!/usr/bin/env bash
# Post Step 5: Docker Hardened Images. Needs a manual login first (interactive):
#   limactl shell --workdir / dockerlab sudo docker login dhi.io
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
if ! grep -q 'dhi.io' /root/.docker/config.json 2>/dev/null; then echo "SKIP: not logged in to dhi.io"; exit 0; fi
for i in dhi.io/python:3.13 dhi.io/python:3.13-dev; do
  echo "--- $i"; docker pull -q "$i" || continue
  docker inspect -f 'User={{.Config.User}} Entrypoint={{.Config.Entrypoint}} Cmd={{.Config.Cmd}} Size={{.Size}}' "$i"
done
echo "--- shell in runtime image (expect failure)"; docker run --rm --entrypoint sh dhi.io/python:3.13 -c true 2>&1 | tail -1
echo "--- post example run against real DHI image"
docker run --rm --user 10001:10001 --read-only --cap-drop ALL --security-opt no-new-privileges:true dhi.io/python:3.13 python -c 'import os; print("ran as", os.getuid())' 2>&1 | tail -1
echo "--- Trivy HIGH,CRITICAL: community vs DHI"
docker pull -q python:3.13 >/dev/null
for i in python:3.13 dhi.io/python:3.13; do
  printf '%-22s ' "$i"
  docker run --rm --userns=host -v /var/run/docker.sock:/var/run/docker.sock -v trivycache:/root/.cache aquasec/trivy:latest \
    image -q --severity HIGH,CRITICAL --format json "$i" 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); v=[x for r in d.get("Results",[]) for x in (r.get("Vulnerabilities") or [])]; print("HIGH+CRIT =", len(v), " CRIT =", sum(x["Severity"]=="CRITICAL" for x in v))'
done
R
