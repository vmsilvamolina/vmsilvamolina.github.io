#!/usr/bin/env bash
# Post Step 3: daemon.json baseline with userns-remap; check side effects the post lists.
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
echo "--- images before: $(docker images -q | wc -l)"
cat > /etc/docker/daemon.json <<'J'
{
  "userns-remap": "default",
  "no-new-privileges": true,
  "icc": false,
  "live-restore": true,
  "userland-proxy": false,
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
J
systemctl restart docker && systemctl is-active docker
echo "--- SecurityOptions"; docker info --format '{{json .SecurityOptions}}'
echo "--- dockremap"; id dockremap; grep dockremap /etc/subuid /etc/subgid
echo "--- data dir"; ls -ld /var/lib/docker/*.*/ 2>&1
echo "--- images after (expected 0, hidden): $(docker images -q | wc -l)"
docker pull -q busybox >/dev/null; docker pull -q python:3.13-slim >/dev/null
echo "--- uid_map / NoNewPrivs (no flag passed)"; docker run --rm busybox sh -c 'cat /proc/self/uid_map; grep NoNewPrivs /proc/self/status'
echo "--- container root as seen from host"; docker run -d --name sleeper busybox sleep 60 >/dev/null; ps -o user,uid,cmd -C sleep | grep 'sleep 60'; docker rm -f sleeper >/dev/null
echo "--- incompatibilities"
for f in "--network=host" "--pid=host" "--privileged"; do printf '%-14s ' "$f"; docker run --rm $f busybox true 2>&1 | tail -1 | cut -c1-140; [ ${PIPESTATUS[0]} -eq 0 ] && echo ok; done
printf '%-14s ' "--privileged --userns=host"; docker run --rm --privileged --userns=host busybox true && echo ok
echo "--- mknod"; docker run --rm busybox mknod /tmp/n c 1 3 2>&1 || true
echo "--- AF_ALG under userns-remap"
docker run --rm python:3.13-slim python3 -c 'import socket
try: socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("AF_ALG OPEN")
except Exception as e: print("BLOCKED:", e)'
docker run --rm --security-opt seccomp=unconfined --security-opt apparmor=unconfined python:3.13-slim python3 -c 'import socket
try: socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("no profiles + userns: AF_ALG OPEN")
except Exception as e: print("no profiles + userns: BLOCKED:", e)'
R
