---
title: 'AWS Credential Daemon: Scoped AWS Credentials for AI Agents'
author: Victor Silva
date: 2026-12-05T13:25:24+00:00
layout: post
permalink: /aws-credential-daemon-ai-agents/
excerpt: "AWS Credential Daemon keeps AWS keys off developer laptops. I tested it with an AI agent: boundary policies hold, but same-user reads need no approval."
categories:
  - AWS
  - Security
  - DevOps
tags:
  - aws
  - aws-credential-daemon
  - credsd
  - iam-identity-center
  - sts
  - ai-agents
  - least-privilege
  - devsecops
---

Before installing anything, I asked the AI agent I work with to list what it could read in my `~/.aws` folder. It didn't need any special trick. The agent runs as my user, so it found `~/.aws/credentials` with an access key, a secret and a session token, and a cache file from `aws login` holding `accessKeyId`, `secretAccessKey`, `sessionToken` and a `refreshToken`. That last one is the problem: a refresh token keeps minting new sessions, so a copy of that file is worth a lot more than one hour of access.

That's the problem the **AWS Credential Daemon** (`credsd`) is built for. AWS released it in preview on December 1, 2026. It's an open source local daemon (Apache 2.0, [aws/credential-daemon](https://github.com/aws/credential-daemon)) that keeps long-lived AWS credentials sealed away from your user's processes, hands out short-lived sessions over a local socket, and, since v0.3.0, lets you give an AI coding agent its own credential with a permission ceiling that AWS enforces. I first read about it in [this Builder Center post](https://builder.aws.com/content/3MyFfnPSX4WndPimxw5NiOI3e5i/keep-aws-credentials-off-developer-laptops-with-aws-credential-daemon), then spent an afternoon testing it on my Mac against my own AWS account, with the agent itself making the calls.

Short version: the boundary policies work exactly as advertised, and the approval gates did stop every change I tried. But an agent running as you can still ask the daemon for *your* credential, with no approval at all. AWS documents that limitation, and it decides how you should set this up.

## How credsd works

credsd ships as two binaries. `credsd` is the daemon and `creds` is the client. The pieces that matter:

- **Sealed storage.** Each data directory has one random 256-bit master key, and secrets are encrypted with AES-256-GCM under it. On macOS, the signed release keeps that key in the data-protection keychain, which only releases it to the AWS-signed binary. On Linux it uses a TPM 2.0. Without a TPM you have to opt in to a plain key file explicitly; installation fails closed instead of downgrading quietly.
- **A local socket.** Tools ask the daemon over a Unix socket. The daemon identifies the caller by its kernel-reported UID, not by a token.
- **`credential_process`.** The AWS CLI and SDKs call `creds get ... --format credential-process` and receive temporary credentials. Anything built on them (Terraform, the CDK) works the same way.
- **Boundary policies (v0.3.0).** You attach a policy to a stored credential, and every session the daemon serves for it is narrowed through the new [`sts:GetScopedCredentials`](https://docs.aws.amazon.com/STS/latest/APIReference/API_GetScopedCredentials.html) API, announced on November 19. Effective permissions are role ∩ boundary ∩ an optional per-request policy, and AWS enforces the result when it issues the session.
- **Approval gates.** Reading a credential needs no approval. Replacing a boundary, removing one, or deleting a credential needs `sudo` or Touch ID.
- **An audit log** that records the process tree behind every request and tries to tag known AI agents.

credsd supports IAM Identity Center, IAM user keys (exchanged through `GetSessionToken`), `aws login`, Roles Anywhere, web identity and a few non-AWS secret types. I used Identity Center, because I wanted the agent to have its own IAM role, and that's the cleanest way to get one.

## The lab

Everything below ran on an Apple silicon Mac with credsd v0.3.0 and AWS CLI 2.37.9, against a personal account. The account was already the management account of an organization, so I only had to enable IAM Identity Center (single region, `us-east-1`). Identity Center, IAM and STS cost nothing; the only billable resource was a test S3 bucket with two tiny objects.

I created two permission sets. Both get `ReadOnlyAccess` plus this inline policy, so on paper the agent's role can write to the bucket and read IAM:

{% highlight json %}
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "LabBucketReadWrite",
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
      "Resource": "arn:aws:s3:::credsd-lab-1e48ce93/*"
    },
    {
      "Sid": "LabBucketList",
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::credsd-lab-1e48ce93"
    },
    {
      "Sid": "CredsdScopeDown",
      "Effect": "Allow",
      "Action": "sts:GetScopedCredentials",
      "Resource": "*"
    }
  ]
}
{% endhighlight %}

`Developer` is for me. `AgentReadOnly` is for the agent, and the name is a little ironic on purpose: the role itself is not read-only, and the boundary is what's supposed to make it so. Note the `sts:GetScopedCredentials` statement. Without it in the role's effective permissions, credsd can't scope anything and returns `SCOPE_DENIED`.

### Installing and verifying the release

The macOS package installs per user, as a LaunchAgent, without admin rights. Verify the signature before you install it:

{% highlight bash %}
base=https://github.com/aws/credential-daemon/releases/download/v0.3.0
curl -fsSLO "$base/credsd-macos-aarch64.pkg"
curl -fsSLO "$base/credsd-macos-aarch64.pkg.sig"
curl -fsSL https://raw.githubusercontent.com/aws/credential-daemon/main/KEYS | gpg --import
gpg --fingerprint aws-credential-daemon@amazon.com
gpg --verify credsd-macos-aarch64.pkg.sig credsd-macos-aarch64.pkg
installer -pkg credsd-macos-aarch64.pkg -target CurrentUserHomeDirectory
{% endhighlight %}

The fingerprint should be `91AA 53FE 815B 7D0D C20D 1467 189A 6EBA E4B4 D2A4`, which is what the [AWS CLI install guide](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-credsd-install.html) publishes. Mine matched, and `gpg` reported `Good signature from "AWS Credential Daemon <aws-credential-daemon@amazon.com>"`. After that, `credsd status` showed the daemon running with the keychain backend:

{% highlight bash %}
installed: true
running:   true
binary:    /Users/victor/Applications/Credsd.app/Contents/MacOS/credsd
args:      --storage-backend data-protection-keychain serve
backend:   data-protection-keychain
socket:    /Users/victor/Library/Application Support/credsd/credsd.sock
{% endhighlight %}

`codesign -dvvv` on the binary showed hardened runtime (`flags=0x10000(runtime)`) and Team ID `94KV3E626L`. That matters more than it looks: on the user-scoped macOS install the daemon runs as *you*, and the protection comes from the keychain releasing the key only to that signed binary.

<img src="/assets/images/postsImages/AWS_Credsd_01.webp" class="alignnone" alt="Signature verification of the credsd package and credsd status showing the data-protection keychain backend">

### Two credentials, two profiles

One credential for me, one for the agent. The agent's is marked as an agent identity and gets its boundary at creation time:

{% highlight bash %}
creds bootstrap --credential work aws-idc-sso \
  --start-url https://d-xxxxxxxxxx.awsapps.com/start --sso-region us-east-1 \
  --account-id 123456789012 --role-name Developer

creds bootstrap --credential agent-ro aws-idc-sso \
  --start-url https://d-xxxxxxxxxx.awsapps.com/start --sso-region us-east-1 \
  --account-id 123456789012 --role-name AgentReadOnly \
  --identity-type agent \
  --boundary-policy file:///Users/victor/lab/policies/agent-boundary.json
{% endhighlight %}

Each bootstrap opens the browser for the Identity Center sign-in and shows a device code to confirm. The boundary only allows reading the lab bucket, and it keeps `sts:GetScopedCredentials` so a consumer can narrow further:

{% highlight json %}
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadLabBucket",
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:ListBucket"],
      "Resource": ["arn:aws:s3:::credsd-lab-1e48ce93", "arn:aws:s3:::credsd-lab-1e48ce93/*"]
    },
    {
      "Sid": "KeepScopingForConsumers",
      "Effect": "Allow",
      "Action": "sts:GetScopedCredentials",
      "Resource": "*"
    }
  ]
}
{% endhighlight %}

The bootstrap checks the policy with AWS before storing it and printed `boundary sha256:bc4a712ef406d721 (verified with AWS)`. Boundaries are capped at 2,048 bytes once compacted; mine was 308.

Then the profiles in `~/.aws/config`. Use absolute paths: `credential_process` runs without a shell, so `~` and `$HOME` don't expand.

{% highlight ini %}
[profile credsd-work]
region = us-east-1
credential_process = /Users/victor/.local/bin/creds get --credential work --format credential-process

[profile credsd-agent]
region = us-east-1
credential_process = /Users/victor/.local/bin/creds get --credential agent-ro --agentic --format credential-process
{% endhighlight %}

One trap the docs warn about twice: the CLI and SDKs read `AWS_*` environment variables and `~/.aws/credentials` *before* `credential_process`. If you leave old keys there, the profile silently keeps using them.

## Does the boundary hold?

Each profile came back with its own role:

{% highlight bash %}
$ aws sts get-caller-identity --profile credsd-work --query Arn --output text
arn:aws:sts::<acct>:assumed-role/AWSReservedSSO_Developer_7f8ba7e9ea10bedf/victor-lab

$ aws sts get-caller-identity --profile credsd-agent --query Arn --output text
arn:aws:sts::<acct>:assumed-role/AWSReservedSSO_AgentReadOnly_26eac684429cba61/victor-lab
{% endhighlight %}

The agent profile could list the bucket and read `seed.txt`. Then I tried the two things its role allows and its boundary doesn't:

{% highlight bash %}
$ aws s3 cp work.txt s3://credsd-lab-1e48ce93/reports/agent-test.txt --profile credsd-agent
upload failed: ... An error occurred (AccessDenied) when calling the PutObject operation:
User: arn:aws:sts::<acct>:assumed-role/AWSReservedSSO_AgentReadOnly_26eac684429cba61/victor-lab
is not authorized to perform: s3:PutObject on resource: "arn:aws:s3:::credsd-lab-1e48ce93/reports/agent-test.txt"
because no session policy allows the s3:PutObject action

$ aws iam list-users --profile credsd-agent
An error occurred (AccessDenied) when calling the ListUsers operation: ...
because no session policy allows the iam:ListUsers action
{% endhighlight %}

"No session policy allows" is the giveaway: the boundary travels as a session policy on the credential AWS issued, so it doesn't depend on the agent behaving. The same `PutObject` from `credsd-work`, with an identical inline policy on its role, succeeded.

The per-request layer works too. I asked for agent credentials with an extra list-only policy, exported them with `--format shell`, and listing still worked while reading the object failed with `403 Forbidden`:

{% highlight bash %}
eval "$(creds get --credential agent-ro --agentic \
  --policy file:///tmp/list-only.json --format shell)"
aws s3 ls s3://credsd-lab-1e48ce93/reports/          # works
aws s3 cp s3://credsd-lab-1e48ce93/reports/seed.txt - # 403
{% endhighlight %}

The sessions the daemon served lasted one hour, matching the permission set's `PT1H`.

<img src="/assets/images/postsImages/AWS_Credsd_02.webp" class="alignnone" alt="Agent profile denied s3:PutObject and iam:ListUsers because no session policy allows them, while the human profile can write">

## What it doesn't stop

This is the part I'd want any team adopting credsd to read first. From the same process that ran all the tests above (an AI agent, running as my user) I asked for the *human* credential:

{% highlight bash %}
$ creds get --credential work --format shell
export AWS_ACCESS_KEY_ID=<redacted>
export AWS_SECRET_ACCESS_KEY=<redacted>
export AWS_SESSION_TOKEN=<redacted>
{% endhighlight %}

No prompt, no approval. That's by design. The [key-security notes](https://github.com/aws/credential-daemon/blob/main/docs/key-security.md) in the repo list "code running as the developer cannot get credentials" as something that is **not** true, because it can ask the daemon over the socket, and the approval docs explain that reads are never gated: a process you run as yourself is a process you chose to give your credentials to.

So what does credsd actually change for a prompt-injected agent? It can no longer copy a file and use your access from somewhere else for weeks. The long-lived Identity Center token is sealed, and what the agent can get is a one-hour session while it's running on your machine. That's a real improvement. It's not isolation. If the agent can run `creds get --credential work`, it has your permissions for the next hour.

What closes the gap is the combination AWS recommends: give the agent its own credential, with its own role and a boundary, and run it somewhere it can't reach the socket for yours. AWS points to [Strands Box](https://github.com/strands-agents/box) for the sandbox half, where the agent sees placeholder keys and requests get signed outside the sandbox. I didn't test Box here.

<img src="/assets/images/postsImages/AWS_Credsd_03.webp" class="alignnone" alt="The agent process asking credsd for the human work credential and receiving it without approval">

## The approval gates

Reading is open; changing things isn't. From the agent's process I tried to widen its own boundary to `"Action": "*"`, remove it, and delete my `work` credential. All three were parked:

{% highlight bash %}
$ creds boundary set --credential agent-ro --policy file:///tmp/wide.json
Approval required: replace the boundary of credential 'agent-ro'
      current  sha256:bc4a712ef406d72126c31262a89d33b5bdfa0e1188338c50c8c393b15d7a2ba1
      new      sha256:113496d8f8dd96a266c613bbe29e56385781f6c9323dab4dc33b9b64e27750e8
      ...
Pending request req-643a3d205f57 (expires in 15m).
Approve from a privileged session:

  sudo creds request approve req-643a3d205f57
{% endhighlight %}

`creds remove --credential work` asked for a `y/N` confirmation first, and answering `y` still produced an approval request. I withdrew all three with `creds request withdraw` and nothing changed. If you'd rather approve with your finger than with `sudo`, `creds presence enroll` sets up Touch ID (enrolling it needs `sudo` once).

There's a second layer I hadn't expected. The per-user config files are sealed against a snapshot. When I edited `credentials.toml` by hand and swapped the agent's role from `AgentReadOnly` to `Developer`, the daemon refused to serve anything:

{% highlight bash %}
error: configuration error: config drifted: credential 'agent-ro' credential sources
(credentials.toml) have drifted from their sealed snapshot; run: creds revalidate
{% endhighlight %}

`creds revalidate` needs approval too. Restoring the original file brought everything back. The secrets themselves never touch that file: the credential directories only hold `sso_token.enc`, and `credentials.toml` had no secret-looking strings at all.

One gap in the gates: `creds logout` is explicitly not gated. An agent can sign a credential out, and you'd have to sign back in through the browser. That's a denial of service, not an escalation, but it's worth knowing.

<img src="/assets/images/postsImages/AWS_Credsd_04.webp" class="alignnone" alt="Attempts to widen the boundary, remove it and delete a credential, each parked as a pending approval request">

## Agent detection missed my agent

credsd's audit log records every request with the calling process tree and a `signal` field: `confirmed_agent`, `unreported_agent` (an agent is in the ancestry but didn't pass `--agentic`), `claim_only`, `no_agent` and so on. The built-in list of agent binaries includes `claude`, `kiro-cli` and `kiro` as verified by AWS.

Every request from my session came back as `no_agent` for `work` and `claim_only` for `agent-ro`. The second one only "knew" about the agent because my profile passes `--agentic`. The process tree in the log showed why:

{% highlight bash %}
creds          /Users/victor/Applications/Credsd.app/Contents/Resources/creds
bash           /bin/bash
zsh            /bin/zsh
2.1.336        /Users/victor/.local/share/claude/versions/2.1.336
zsh            /bin/zsh
tmux           /opt/homebrew/Cellar/tmux/3.6b/bin/tmux
{% endhighlight %}

Claude Code's native installer runs the binary under a versioned filename; `claude` is just a symlink. credsd matches on the binary name, sees `2.1.336`, and moves on. Adding the version to `agent_binaries` isn't a fix either, and the lab proved that by accident: Claude Code updated itself to `2.1.337` halfway through the afternoon.

I then tested whether an agent could tamper with that list. I let it edit `callers/<uid>/config.toml`, first adding names and then replacing the list with one that leaves it out. The result is good news for credsd: the daemon logged `drift.refused` for `config.toml` and stopped serving until `creds revalidate`, which needs approval. So an agent can't quietly remove itself from detection.

The docs call agent tagging best-effort, and that's accurate. Treat the `signal` field as a hint. The thing that reliably separated the agent from me was the dedicated role.

## What AWS sees

CloudTrail's event history (no trail needed) showed each scoped session as a `GetScopedCredentials` call under the `AgentReadOnly` role, with the boundary in `requestParameters.policy`. The two-layer request with the list-only policy showed up as `scopedPoliciesCount: 2`. The denied `iam:ListUsers` showed `AccessDenied` under the agent's role, clearly separate from my human identity.

There's a detail here that works in your favor. When I tried to widen the boundary, credsd checked the new `"Action": "*"` policy with AWS *before* parking the request, so the attempt appears in CloudTrail even though nobody approved it. An alert on `GetScopedCredentials` events whose policy contains `"Action":"*"` is a cheap way to see an agent trying to escalate.

Two caveats from the [IAM documentation for GetScopedCredentials](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_credentials_temp_control-access_getscopedcredentials.html): a scoped session keeps its parent's principal ARN, so to tell sessions of the same role apart you join on `accessKeyId`. And if the scoped credentials can call `sts:AssumeRole`, the new role session isn't scoped. Keep `sts:AssumeRole*` out of agent boundaries, as I did here by simply not allowing it.

<img src="/assets/images/postsImages/AWS_Credsd_05.webp" class="alignnone" alt="CloudTrail GetScopedCredentials events under the AgentReadOnly role with the boundary policy and layer count">

## Where it sits next to aws-vault and Granted

The obvious question is "isn't this just aws-vault?" The repo's [overview](https://github.com/aws/credential-daemon/blob/main/docs/overview.md) answers it directly: aws-vault and Granted are the closest neighbors, but they run as your user and reach the OS keystore with your user's permissions. credsd puts a separate daemon between your processes and the keystore, gates changes behind approval, and handles non-AWS secrets with the same model.

In practice, the differences that matter for agents are these:

| | `aws sso login` / `aws login` | aws-vault / Granted | credsd |
|---|---|---|---|
| Where the long-lived token lives | Plaintext JSON under `~/.aws/sso/cache` or `~/.aws/login/cache` | OS keychain, unlocked by your user | Sealed under a key only the signed daemon can use |
| Can a same-user process copy it and leave? | Yes, it's a file | Depends on keychain unlock and prompts | No, it can only request sessions on this machine |
| Can a same-user process get a session? | Yes | Yes | Yes |
| Per-credential ceiling enforced by AWS | No | No | Yes, boundary via `GetScopedCredentials` |
| Changes gated by approval | No | No | Yes, `sudo` or Touch ID |
| Audit of which process asked | No | No | Local log with the process tree |

The third row is the same for all three, and it's the one people tend to forget. None of these tools can tell the difference between you running `aws s3 ls` and an agent running it as you. What credsd adds is that a stolen file isn't worth anything anymore, and that you can give the agent a separate credential whose limits it can't widen on its own. That's why the boundary is the feature I'd build a rollout around, more than the keychain.

## How I'd roll this out

- **Kill the plaintext first.** Run `grep -rIlE "AKIA[0-9A-Z]{16}" ~/.aws ~/code`, check the IAM credential report, and delete keys you don't need. If one does leak anyway, the [leaked AWS access keys playbook](/leaked-aws-access-keys-detect-remediate/) covers containment. Then clear the `~/.aws/sso/cache`, `~/.aws/login/cache` and `~/.aws/credentials` entries that credsd replaces, because they take precedence.
- **One credential per agent, never your own.** Its own permission set, `--identity-type agent`, a boundary built from what the task needs, and no `sts:AssumeRole` in it.
- **Run agents where they can't reach your socket.** A sandbox, a separate OS user or a VM. Without that, the boundary limits the agent's *own* credential and nothing stops it from asking for yours.
- **Keep sessions short.** Scoped sessions can't outlive the base session they come from, so the permission set's session duration is your lever. I used `PT1H`. (The IAM docs also suggest an SCP that caps `sts:DurationSeconds` on `GetScopedCredentials`, but credsd's own spec says the daemon never sends that parameter, so don't count on it here.)
- **Watch CloudTrail, not just the local log.** `GetScopedCredentials` events tell you which boundary each session carried, and failed widening attempts show up there too.
- **Remember it's a preview.** The docs warn that commands, config and on-disk formats can change between releases without a migration path. I'd use it on developer machines today, not in an automated pipeline. Windows isn't supported yet; AWS says early 2027.

## Conclusion

I went in expecting a nicer `aws-vault`. The useful part turned out to be the boundary. `GetScopedCredentials` lets you give an agent a credential whose ceiling AWS enforces, and in the lab that held for every call I threw at it, including changes the agent tried to make to its own limits. The sealed storage and the drift checks are solid too.

The part that doesn't change is that the socket trusts your UID. An agent running as you can read your credential the same way `aws` does, and the agent detector didn't even recognize the agent that was doing it. So credsd doesn't make it safe to run an agent next to your credentials. What it gives you is a clean way to issue the agent its own scoped credential, and that only helps if the agent can't reach yours.

Happy scripting!
