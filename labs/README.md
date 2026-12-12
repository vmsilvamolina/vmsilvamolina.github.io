# Blog labs

Reproducible validations for published posts. One folder per post, named after the post's permalink slug.

Each lab has:

- `README.md` — what the post claims, which claims are unverified, how to run the lab, and the screenshot checklist.
- `lab.env.example` — copy to `lab.env` (gitignored) and fill in.
- `scripts/NN-*.sh` — run in order. `90-teardown.sh` always last.
- Terraform stacks where the post uses them.
- `results/` (gitignored) — raw command output captured by the scripts, used to update the post.

Screenshots go to `assets/images/postsImages/` using the existing naming convention (`<PREFIX>_<NN>.png`) and are embedded as:

```html
<img src="/assets/images/postsImages/OCI_TFState_01.png" class="alignnone">
```

This folder is excluded from the Jekyll build (`_config.yml`). State files, tfvars, keys and results are gitignored.

| Post | Lab | Status |
|---|---|---|
| [Terraform OCI Backend: Securing State in Object Storage](/oci-terraform-backend-object-storage/) | [oci-terraform-backend-object-storage](oci-terraform-backend-object-storage/) | run 2026-11-11, post corrected (6a8061b) — **pending: screenshots + teardown** |
| [AWS Credential Daemon: Scoped AWS Credentials for AI Agents](/aws-credential-daemon-ai-agents/) | [aws-credsd-ai-agent-credentials](aws-credsd-ai-agent-credentials/) | run 2026-12-04 (Mac + personal AWS account) — post + screenshots done; AWS resources deleted 2026-12-05 (Identity Center kept, empty). local cleanup done 2026-12-05 (credsd uninstalled + key purged, ~/.aws/config restored). committed e86246f — DONE |
| [Docker Host Hardening After the runc and Copy Fail Escapes](/docker-host-hardening-container-escapes/) | [docker-host-hardening-container-escapes](docker-host-hardening-container-escapes/) | run 2026-12-04 (local Lima VM, arm64) — done — post + screenshots committed 5b4b50c, VM deleted 2026-12-04 |
| [MySQL Dynamic Data Masking for AI Agents on OCI HeatWave](/mysql-dynamic-data-masking-ai-agents-oci/) | [mysql-dynamic-data-masking-ai-agents-oci](mysql-dynamic-data-masking-ai-agents-oci/) | run 2026-11-14 (HeatWave + EE self-managed) — post needs rewrite (title, HeatWave claim) |

## Pending

### oci-terraform-backend-object-storage (infra still UP in compartment `tfstate`, sa-saopaulo-1)

1. Screenshots `OCI_TFState_01..12` (checklist in the lab README). None exist yet.
   - Console (Victor, browser): 01 bucket details, 02 lifecycle rules, 03 bucket logs, 10 Logging Search (redact email).
   - Terminal (can be rendered from `results/*.txt` with `freeze`, `brew install charmbracelet/tap/freeze`): 04 migrate, 05 lock 412, 06 `.lock` object list, 07 2nd apply fail (4 perms), 08 success with OVERWRITE, 09 lock versions, 11 outsider init 404, 12 prefix policy init fail. Redact email/OCIDs.
2. Embed in post, commit `docs(oci-terraform-backend-object-storage): add lab screenshots`.
3. `labs/oci-terraform-backend-object-storage/scripts/90-teardown.sh`.
4. After vault is deleted (≥7 days in PENDING_DELETION): delete compartment `tfstate` manually.
