#!/usr/bin/env bash
# Create a clean Ubuntu 24.04 VM: no host mounts, no bundled containerd.
source "$(dirname "$0")/lib.sh"; capture
hdr "Create + start Lima VM $VM"
if ! limactl list -q 2>/dev/null | grep -qx "$VM"; then
  limactl create --name="$VM" --tty=false --cpus=2 --memory=4 --disk=30 \
    --set '.mounts=[] | .containerd.system=false | .containerd.user=false' \
    template:ubuntu-24.04
fi
limactl start "$VM"
limactl list "$VM"
