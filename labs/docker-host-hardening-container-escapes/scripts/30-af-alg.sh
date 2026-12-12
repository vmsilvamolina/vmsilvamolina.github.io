#!/usr/bin/env bash
# Post Step 6 / Copy Fail: harmless AF_ALG socket-open test under different profile combinations.
# No exploit code. seccomp/apparmor=unconfined is fine here: throwaway VM.
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
IMG=python:3.13-slim
docker pull -q $IMG >/dev/null
T='import socket
try:
    socket.socket(socket.AF_ALG, socket.SOCK_SEQPACKET, 0); print("AF_ALG OPEN - exposed")
except Exception as e:
    print("BLOCKED:", type(e).__name__, e)'
run(){ printf '%-45s ' "$1"; shift; docker run --rm "$@" $IMG python3 -c "$T" 2>&1 | tail -1; }
echo "--- host (unprivileged user, baseline: kernel allows AF_ALG?)"
sudo -u nobody python3 -c "$T"
echo "--- containers"
run 'default profiles'
run 'seccomp=unconfined (AppArmor only)'          --security-opt seccomp=unconfined
run 'apparmor=unconfined (seccomp only)'          --security-opt apparmor=unconfined
run 'seccomp+apparmor unconfined (no profiles)'   --security-opt seccomp=unconfined --security-opt apparmor=unconfined
run '--cap-drop ALL --read-only (checklist flags)' --cap-drop ALL --read-only
echo "--- AppArmor rule present in loaded docker-default?"
grep -rl 'network alg' /etc/apparmor.d 2>/dev/null || echo "profile is generated in-memory; checking via apparmor_parser not possible here"
R
