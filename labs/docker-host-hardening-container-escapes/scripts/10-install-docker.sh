#!/usr/bin/env bash
# Install Docker Engine from Docker's apt repo (docker-ce + containerd.io), as the post assumes.
source "$(dirname "$0")/lib.sh"; capture
hdr "Install docker-ce from download.docker.com"
vm_root <<'R'
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl uidmap git >/dev/null
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" > /etc/apt/sources.list.d/docker.list
apt-get update -qq
apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras >/dev/null
systemctl is-active docker
dpkg -l docker-ce containerd.io | awk '/^ii/{print $2, $3}'
R
