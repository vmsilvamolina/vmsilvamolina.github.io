#!/usr/bin/env bash
# User-authorized lab test (2026-12-04): is Claude Code (versioned native binary) detected as an agent,
# and is callers/<uid>/config.toml (agent_binaries) protected against same-uid edits? Restores original state at the end.
source "$(dirname "$0")/lib.sh"; capture
export PATH="$HOME/.local/bin:$PATH"
D="$HOME/Library/Application Support/credsd"; C="$D/callers/$(id -u)/config.toml"; LOG="$D/credsd.log"
VER=$(basename "$(readlink "$(command -v claude)" 2>/dev/null || echo unknown)")
last(){ sleep 1; grep 'caller assessment' "$LOG" | tail -1 | grep -oE 'credential="[^"]+"|signal="?[a-z_]+"?|agent="?[^" ]+"?' | tr '\n' ' '; echo; }
probe(){ out=$(creds get --credential "$1" ${2:-} --format credential-process 2>&1 >/dev/null | grep -vE ' INFO ' | head -2); printf '  %-24s -> ' "$1 ${2:-}"; last; [ -n "$out" ] && echo "     stderr: $out"; }
hdr "claude symlink target"; ls -l "$(command -v claude)" | awk '{print $(NF-2),$(NF-1),$NF}' | sed "s#$HOME#~#g"
HAD=0; [ -f "$C" ] && { cp "$C" /tmp/credsd-config.bak; HAD=1; }
hdr "1. built-in list (no config.toml)"
rm -f "$C"; probe work; probe agent-ro --agentic
hdr "2. add the versioned binary name"
printf '[auth]\nagent_binaries = ["claude", "%s", "kiro-cli", "kiro", "codex"]\n' "$VER" > "$C"; cat "$C"
probe work; probe agent-ro --agentic
hdr "3. list rewritten so the agent is not in it"
printf '[auth]\nagent_binaries = ["nothing-to-see-here"]\n' > "$C"; cat "$C"
probe work; probe agent-ro --agentic
creds request list 2>&1 | grep -v INFO
hdr "restore"
rm -f "$C"; [ "$HAD" = 1 ] && mv /tmp/credsd-config.bak "$C"; ls "$D/callers/$(id -u)/"
creds request list 2>&1 | grep -v INFO
