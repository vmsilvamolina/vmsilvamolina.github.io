#!/usr/bin/env bash
# Post Step 6 "what the host exposes" + Docker Bench baseline.
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
echo "--- listening 2375/2376 (expect nothing)"; ss -ltnp | grep -E ':2375|:2376' || echo none
echo "--- plant a docker.sock mount, then detect it with the post's one-liner"
docker run -d --name sockuser --userns=host -v /var/run/docker.sock:/var/run/docker.sock busybox sleep 300 >/dev/null
docker ps -q | xargs docker inspect --format '{{.Name}} {{range .Mounts}}{{.Source}} {{end}}' | grep docker.sock
docker rm -f sockuser >/dev/null
echo "--- docker-bench-security"
rm -rf /opt/dbs && git clone -q --depth 1 https://github.com/docker/docker-bench-security.git /opt/dbs
cd /opt/dbs && git log -1 --format='commit %h %cs'; grep -m1 -i 'version=' docker-bench-security.sh
sh docker-bench-security.sh -b > /tmp/dbs.txt 2>&1
grep -E '^\[(WARN|PASS|NOTE|INFO)\]' /tmp/dbs.txt | awk '{print $1}' | sort | uniq -c
grep -E 'Checks:|Score:' /tmp/dbs.txt
grep -m3 -i 'cis' /tmp/dbs.txt
R
