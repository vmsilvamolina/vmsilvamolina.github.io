# Lab: AWS Credential Daemon (credsd) for AI agents

Post: [/aws-credential-daemon-ai-agents/](/aws-credential-daemon-ai-agents/) (`_posts/2026/2026-12-04-aws-credential-daemon-ai-agents.md`)

Runs on an Apple silicon Mac (signed credsd v0.3.0 pkg, data-protection keychain) against a personal AWS account
(management account of an existing org, IAM Identity Center enabled manually in us-east-1, single region). Cost ~$0 (one S3 bucket).

## Run

| Script | What |
|---|---|
| (console, manual) | Enable Identity Center (org instance); create user `victor-lab` with one-time password |
| `00-aws-setup.sh` | S3 bucket + permission sets `Developer`, `AgentReadOnly` (ReadOnlyAccess + bucket RW + `sts:GetScopedCredentials`) |
| `05-assign.sh` | Assign `victor-lab` to both permission sets |
| `10-install-credsd.sh` | Download + GPG-verify + install pkg, `credsd status`, codesign |
| `15-baseline` (inline) | What a same-user agent can read in `~/.aws` (key names only) |
| `creds bootstrap` x2 (manual, browser) | `work` (Developer), `agent-ro` (AgentReadOnly, `--identity-type agent`, `policies/agent-boundary.json`) |
| `~/.aws/config` | profiles `credsd-work`, `credsd-agent` (backup in `~/.aws/config.pre-credsd-lab`) |
| `30-tests.sh` | identity per profile, boundary below role, per-fetch `--policy`, same-uid read of human credential |
| `40-approvals.sh` | widen/remove boundary, remove credential → pending approval; credentials.toml drift |
| `50-agent-detection.sh` | Claude Code native (versioned binary) not detected; config.toml drift (user-authorized) |
| `60-cloudtrail.sh` | GetScopedCredentials events, AccessDenied under agent role |
| `ss_build.py` | screenshots `AWS_Credsd_01..05` |
| `90-teardown.sh` | delete assignments, permission sets, user, bucket; logout + restore `~/.aws/config`; `credsd uninstall`. Keeps Identity Center (empty) |

## Results

| # | Claim | Result |
|---|---|---|
| 1 | Signed pkg, GPG fingerprint matches AWS docs, keychain backend, hardened runtime | PASS |
| 2 | Plaintext creds before: `~/.aws/credentials` (session token), `~/.aws/login/cache` (refreshToken) | PASS (observed) |
| 3 | Separate role per profile | PASS |
| 4 | Boundary narrows below role (`PutObject`, `iam:ListUsers` → "no session policy allows") | PASS |
| 5 | Per-fetch `--policy` adds a layer (list ok, GetObject 403) | PASS |
| 6 | Same-uid process gets human credential without approval | CONFIRMED (documented limitation) |
| 7 | boundary set/unset, remove credential → approval required | PASS |
| 8 | credentials.toml hand-edit → `config drifted`, refuses to serve | PASS |
| 9 | Claude Code (native installer, `versions/2.1.336`) detected as agent | FAIL — basename match misses it; version changed to 2.1.337 mid-lab |
| 10 | config.toml (`agent_binaries`) edit → `drift.refused`, refuses to serve | PASS (protected) |
| 11 | CloudTrail shows GetScopedCredentials with policy + layer count; widening attempt visible pre-approval | PASS |
