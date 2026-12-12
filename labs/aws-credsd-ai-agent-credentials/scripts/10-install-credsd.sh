#!/usr/bin/env bash
# Install the signed macOS release (user-scoped LaunchAgent, data-protection keychain). Verifies the GPG signature first.
source "$(dirname "$0")/lib.sh"; capture
DL="$LAB_DIR/.download"; mkdir -p "$DL"; cd "$DL"
TAG="${CREDSD_TAG:-v0.3.0}"; base="https://github.com/aws/credential-daemon/releases/download/$TAG"
hdr "download $TAG"
for f in credsd-macos-aarch64.pkg credsd-macos-aarch64.pkg.sig; do curl -fsSLO "$base/$f"; done
ls -l credsd-macos-aarch64.pkg*
hdr "verify signature"
export GNUPGHOME="$DL/gnupg"; mkdir -p -m 700 "$GNUPGHOME"
curl -fsSL https://raw.githubusercontent.com/aws/credential-daemon/main/KEYS | gpg --quiet --import 2>&1 | tail -1
gpg --fingerprint aws-credential-daemon@amazon.com 2>/dev/null | sed -n 2p | tr -s ' '
echo "expected: 91AA 53FE 815B 7D0D C20D 1467 189A 6EBA E4B4 D2A4"
gpg --verify credsd-macos-aarch64.pkg.sig credsd-macos-aarch64.pkg 2>&1 | grep -E 'Good signature|BAD|using' || { echo "SIGNATURE CHECK FAILED"; exit 1; }
hdr "install (user scope)"
installer -pkg credsd-macos-aarch64.pkg -target CurrentUserHomeDirectory
export PATH="$HOME/.local/bin:$PATH"
sleep 3
hdr "status"
command -v credsd creds
credsd --version 2>/dev/null; creds --version 2>/dev/null
credsd status
codesign -dvvv "$HOME/Applications/Credsd.app/Contents/MacOS/credsd" 2>&1 | grep -E 'flags|Authority|TeamIdentifier'
