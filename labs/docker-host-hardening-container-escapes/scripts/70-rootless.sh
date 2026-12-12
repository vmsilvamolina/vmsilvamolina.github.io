#!/usr/bin/env bash
# Post "go rootless": disable rootful daemon, install rootless for the lima user, re-run checks.
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
systemctl disable --now docker.service docker.socket
rm -f /var/run/docker.sock
loginctl enable-linger "$(getent passwd 1000 | cut -d: -f1 || true)" 2>/dev/null || true
echo "slirp4netns installed? $(dpkg -l slirp4netns 2>/dev/null | grep -c ^ii)"
R
vm_user <<'U'
dockerd-rootless-setuptool.sh install 2>&1 | tail -5
export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
echo "--- docker info"; docker info --format 'Rootless? {{json .SecurityOptions}}'; docker info 2>/dev/null | grep -iE 'context|network|port driver' | head
docker pull -q busybox >/dev/null; docker pull -q python:3.13-slim >/dev/null
echo "--- uid_map"; docker run --rm busybox cat /proc/self/uid_map
echo "--- container 'root' as seen by the host"; docker run -d --name sl busybox sleep 60 >/dev/null; ps -o user,uid,cmd -C sleep | grep "sleep 60"; docker rm -f sl >/dev/null
echo "--- daemon process owner"; ps -o user,cmd -C dockerd | head -3
echo "--- AF_ALG rootless default / no profiles"
docker run --rm python:3.13-slim python3 -c 'import socket
try: socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("default: AF_ALG OPEN")
except Exception as e: print("default: BLOCKED:", e)'
docker run --rm --security-opt seccomp=unconfined --security-opt apparmor=unconfined python:3.13-slim python3 -c 'import socket
try: socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("no profiles: AF_ALG OPEN")
except Exception as e: print("no profiles: BLOCKED:", e)'
echo "--- checkpoint support rootless (post: restore not available)"; docker checkpoint create x y 2>&1 | tail -1
U
vm_user <<'U2'
export DOCKER_HOST=unix:///run/user/$(id -u)/docker.sock
echo "--- rootless: seccomp=unconfined only (is there an AppArmor fallback?)"
docker run --rm --security-opt seccomp=unconfined python:3.13-slim python3 -c 'import socket
try: socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("seccomp off, rootless: AF_ALG OPEN")
except Exception as e: print("seccomp off, rootless: BLOCKED:", e)'
docker run --rm busybox cat /proc/self/attr/current
echo "--- rootless port driver / network helper"
docker info 2>/dev/null | grep -iE 'rootless|port|net' | head
ps -eo user,comm | grep -iE 'rootlesskit|vsock|gvisor|slirp|vpnkit' | sort -u
U2
