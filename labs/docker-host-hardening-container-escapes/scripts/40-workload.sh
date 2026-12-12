#!/usr/bin/env bash
# Post Step 4 + Step 6: hardened run vs default, checked from inside the container.
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
CHK='grep -E "NoNewPrivs|Seccomp:|CapEff|CapBnd" /proc/self/status; echo "attr: $(cat /proc/self/attr/current 2>&1)"; echo "uid_map: $(cat /proc/self/uid_map)"; touch /should-fail 2>&1 && echo "touch: rootfs WRITABLE" || true; id'
docker pull -q busybox >/dev/null
echo "--- default busybox";  docker run --rm busybox sh -c "$CHK"
echo "--- hardened busybox"; docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges:true busybox sh -c "$CHK"
echo "--- decode default CapBnd"; command -v capsh >/dev/null || apt-get install -y -qq libcap2-bin >/dev/null
capsh --decode="$(docker run --rm busybox awk '/CapBnd/{print $2}' /proc/self/status)"

echo "--- hardened docker run (post example, python:3.13-slim stand-in for dhi.io/python)"
docker rm -f api >/dev/null 2>&1
docker run -d --name api --user 10001:10001 --read-only --tmpfs /tmp:rw,noexec,nosuid,size=64m \
  --cap-drop ALL --security-opt no-new-privileges:true --pids-limit 256 --memory 256m --cpus 1 \
  -p 127.0.0.1:8080:8080 python:3.13-slim python -m http.server 8080 >/dev/null
sleep 3; docker ps --filter name=api --format '{{.Names}} {{.Status}} {{.Ports}}'
curl -s -o /dev/null -w 'curl 127.0.0.1:8080 -> HTTP %{http_code}\n' http://127.0.0.1:8080/
ss -ltn | grep 8080
docker rm -f api >/dev/null

echo "--- compose (post example)"
mkdir -p /tmp/composelab && cd /tmp/composelab
cat > compose.yaml <<'Y'
services:
  api:
    image: python:3.13-slim
    command: ["python", "-m", "http.server", "8080"]
    user: "10001:10001"
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=64m
    cap_drop: [ALL]
    security_opt:
      - no-new-privileges:true
    pids_limit: 256
    mem_limit: 256m
    cpus: 1.0
    ports:
      - "127.0.0.1:8080:8080"
Y
docker compose up -d 2>&1 | tail -2; sleep 3
docker compose ps --format '{{.Name}} {{.Status}}'
docker inspect composelab-api-1 --format 'ReadOnly={{.HostConfig.ReadonlyRootfs}} CapDrop={{.HostConfig.CapDrop}} SecOpt={{.HostConfig.SecurityOpt}} Pids={{.HostConfig.PidsLimit}} User={{.Config.User}}'
docker compose down 2>&1 | tail -1
R
