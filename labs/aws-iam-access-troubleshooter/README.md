# Lab: IAM Access Troubleshooter (authorization IDs on AccessDenied)

Post: `_posts/2026/2026-12-14-*` (scheduled 2026-12-14). Feature launched 2026-11-17.

## Tracks
- **A — AWS Academy Learner Lab** (`academy` profile, temp creds from *AWS Details > AWS CLI*). No IAM creation allowed. `00-academy-probe.sh`.
- **B — personal account** (`personal` profile). Controlled denials, one per policy type. `10` → `20` → `30` → (wait 10 min) `40` → `90`.

Requires AWS CLI ≥ 2.40.4 for `get-request-authorization-policy` (2.37.9 only has `get-request-authorization-details`).

## Claims to verify
| # | Claim (docs) | Script | Result |
|---|---|---|---|
| 1 | AccessDenied message includes "authorization id: <lowercase+digits>" and a console link | 00, 20 | PASS — IAM, SQS errors carry `authorization id: <25 chars>` + console URL. EC2 (RunInstances, DescribeVpcs) and S3 did NOT (2026-12-08) |
| 2 | Details are recorded async; available after N s | 20 (`details after Ns`) | PASS — details available after 7–13 s (polled every 5 s) |
| 3 | `checks` identify the policy type: PRINCIPAL / PERMISSIONS_BOUNDARY / RESOURCE / SESSION | 20 S1–S5 | PARTIAL — boundary/session/principal OK. Same-account SQS resource policy deny appears under the **PRINCIPAL** check (relevantPolicyTypes IDENTITY+RESOURCE); no RESOURCE check emitted |
| 4 | Explicit vs implicit deny reported correctly | 20 S1 vs S2 | PASS — S1 IMPLICIT_DENY (PRINCIPAL, no matched policy) vs S2 EXPLICIT_DENY (sid DenyDeleteQueue=DENY) |
| 5 | Services outside the supported list (S3) return no id | 20 S6 | PASS — s3:ListAllMyBuckets deny has no id |
| 6 | GetRequestAuthorizationPolicy returns the policy as recorded at denial time (inline policy URI generated) | 30 | PASS — inline URIs are `inline:<16 hex>`, different per authorization id. No session policy passed ⇒ recorded SESSION_POLICY `Allow * *` (Version 2008-10-17) |
| 7 | Details and policy permissions are separate actions | 30 reader | PASS — reader with Details only: details OK, Policy → AccessDeniedException |
| 8 | Caller without permission cannot read its own denial | 30 | PASS — caller denied; troubleshooter's own denial has NO authorization id and does not name the action |
| 9 | Authorization id in CloudTrail errorMessage? (not stated in docs) | 40 | PASS — IAM ListRoles + SQS CreateQueue/DeleteQueue: full message incl. id in CloudTrail `errorMessage` (SQS events visible ~10 min later) |
| 10 | Academy: denials carry an id / lab role can call the APIs / SCP content visible | 00 | PASS — voclabs role can call both APIs; student reads 8 SCPs + Pvoclabs1/2 + session policy while `iam:GetPolicyVersion` is explicitly denied (Pvoclabs2) and `organizations:DescribePolicy` is denied. Also: `iam:CreatePolicy` is ALLOWED in Academy (policy created + deleted) |
| 12 | Academy pattern rebuilt in personal account (no SCPs: management account) | 25 | PASS — student role explicitly denied `iam:GetPolicyVersion` (error now names the denying policy ARN, carries an id); same student reads all 4 policies (base, guardrails incl. the deny itself, boundary, session) via `GetRequestAuthorizationPolicy` on its own CreateUser denial |
| 11 | Retention ≥ 24 h | rerun `details <id>` next day | |

## Screenshots
TBD after run (freeze, `scripts/ss_build.py`).
