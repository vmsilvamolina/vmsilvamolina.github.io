#!/usr/bin/env bash
# Post Step 1: what are we really running? (Engine vs runc vs kernel)
source "$(dirname "$0")/lib.sh"; capture
vm_root <<'R'
h(){ printf '\n--- %s\n' "$*"; }
h 'docker version'; docker version --format 'Client {{.Client.Version}} / Engine {{.Server.Version}}'
h 'SecurityOptions'; docker info --format '{{json .SecurityOptions}}'
h 'DefaultRuntime / Runtimes'; docker info --format '{{.DefaultRuntime}} {{json .Runtimes}}'
h 'docker info runc/containerd commit lines'; docker info 2>/dev/null | grep -iE 'runc|containerd version|init version'
h 'runc --version'; runc --version
h 'which runc + owning package'; command -v runc; dpkg -S "$(command -v runc)" 2>&1
h 'containerd --version'; containerd --version
h 'kernel'; uname -r; uname -m
h 'aa-status docker-default'; aa-status 2>/dev/null | grep -E 'docker-default|profiles are in enforce mode' || echo 'no docker-default loaded yet (loads on first container run)'
h 'AF_ALG kernel config'; grep -E 'CONFIG_CRYPTO_USER_API(_AEAD)?=' /boot/config-"$(uname -r)"
h 'Kernel changelog mentions CVE-2026-31431?'
apt-get changelog "linux-image-$(uname -r)" 2>/dev/null | grep -m3 -n 'CVE-2026-31431' || echo 'not found in changelog (check ubuntu.com/security/CVE-2026-31431)'
R
