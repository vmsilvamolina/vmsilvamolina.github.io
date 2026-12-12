# Lab: MySQL Dynamic Data Masking for AI Agents on OCI HeatWave

Validates [/mysql-dynamic-data-masking-ai-agents-oci/](../../_posts/2026/2026-10-03-mysql-dynamic-data-masking-ai-agents-oci.md) against a real HeatWave DB system.

The infra is Always Free where possible: `MySQL.Free`, an A1.Flex VM standing in for the "AI application", a DEFAULT vault and a software key. The DB system is first created **without** `mysql_version`, so the lab records which version OCI picks by default. Then it is upgraded in place to `TARGET_VERSION`.

```
VM "ddm-lab-app" (subnet app 10.0.2.0/24, app-nsg)  --TLS 3306-->  HeatWave (subnet db 10.0.3.0/24, db-nsg)
   ├─ instance principal -> Vault secret (agent_ai password), scoped policy + decoy secret
   └─ mysql client personas: admin, agent_ai, tier2_rep, fraud_an
```

## Run

```bash
cp lab.env.example lab.env   # fill TENANCY_OCID
scripts/00-preflight.sh      # versions offered, MySQL.Free limit, compartment ddm-lab
scripts/10-deploy.sh         # infra, mysql_version unset -> records default version
scripts/11-upgrade.sh        # in-place upgrade to TARGET_VERSION
scripts/20-vm-setup.sh       # client configs per persona, server cert chain
scripts/21-admin-checks.sh   # grants, smoke policy, supported functions
scripts/30-schema.sh         # post schema VERBATIM + seed + persona comparison
scripts/40-semantics.sh      # policy grammar limits, schema gotchas, CTAS, DEFINER/INVOKER views
scripts/50-agent-attacks.sh  # off-script queries as agent_ai, TLS, account limits
scripts/60-audit.sh          # Enterprise Audit filter (verbatim) + read events
scripts/70-python-tool.sh    # post's run_sql tool on the VM (instance principal + Vault)
scripts/80-network.sh        # VM outside app-nsg -> db-nsg refuses 3306
scripts/90-teardown.sh
```

Raw output: `results/*.txt` (gitignored). SQL files: `sql/`. The post's Python tool is extracted verbatim to `app/run_sql.py`.

## Results (run 2026-11-14, sa-saopaulo-1, Terraform 1.15.5, oracle/oci 9.13.0)

Phase 1 ran on HeatWave `MySQL.2` with 9.7.4-u1-cloud and 26.10.0-u1-cloud. Phase 2 (policy semantics) needs a self-managed MySQL Enterprise 9.7 and is still pending.

| # | Claim in the post | Result |
|---|---|---|
| 1 | HeatWave offers 26.7.0, 9.7.2, 8.4.11 | **Outdated.** Offered now: 8.4.8–8.4.13, 9.7.0–9.7.4, 26.7.0, 26.10.0 |
| 2 | 8.4.x is the default for new DB systems | **Wrong (API/Terraform).** `mysql_version` unset → 26.10.0. Always Free *must* use the latest (26.10.0): `Always Free Tier DB Systems must use the latest active available version 26.10.0` |
| 3 | Masking policies need 9.7+ and "you can run them on HeatWave if you pick the right version" | **Wrong.** On 9.7.4 and 26.10.0 the admin lacks `MANAGE_DATA_MASKING_POLICY`. Only `ociadmin@127.0.0.1` holds it (`mysql.global_grants`). `GRANT` → `ERROR 1227 ... GRANT OPTION`. `INSTALL COMPONENT` → `INSERT command denied ... for table 'component'` |
| 4 | Admin may lack the privilege; run the smoke test | **Confirmed.** Smoke test → `ERROR 1227 (42000): Access denied; you need (at least one of) the MANAGE_DATA_MASKING_POLICY privilege(s)` |
| 5 | Supported / unsupported masking functions | **Confirmed.** `mask_pan` → `XXXXXXXXXXXX4242`, `mask_pan_relaxed` → `411111XXXXXX4242`, `mask_inner('+59899120187',0,4)` → `XXXXXXXX0187`. Unsupported functions don't exist |
| 6 | Post schema runs as written | **Partly.** `CREATE MASKING POLICY` fails, but `CREATE TABLE ... MASKING POLICY p_x` is accepted with no policy behind it, and `SHOW CREATE TABLE` shows it |
| 7 | Persona table | **Not reproducible on HeatWave.** Every read of a masked column, any user, → `ERROR 6561 (HY000): MASKING POLICY component error: component is unavailable.` (fail closed). Other columns readable |
| 11 | `MODIFY` without `MASKING POLICY` drops it | **Confirmed (HeatWave, dangling ref).** After `ALTER TABLE customers MODIFY email VARCHAR(254)` email reads in clear |
| 13 | DEFINER view evaluates gatekeeper as definer (unverified) | **Confirmed for explicit gatekeepers.** In a DEFINER view `CURRENT_ROLE_IN('fraud_analyst')` is false for fraud_an (definer = admin), while `CURRENT_ROLE()` shows the *invoker's* role. INVOKER view evaluates per reader but needs base-table SELECT |
| 16 | `mysql.column_masking_policies` | Doesn't exist on HeatWave (`ERROR 1146`) |
| 17 | SET ROLE / ALTER / DROP POLICY denied | **Confirmed** (3530 / 1142 / 1227). `SET ROLE ALL` doesn't escalate |
| 18 | Predicates evaluated on masked value | **Confirmed for the view pattern.** `LIKE 'ana.p%'`, `= clear email`, `pan LIKE '411111%'` → 0 rows; `LIKE 'a***@%'` → 1. `LENGTH()` still leaks length |
| 19 | Lookup by hash works | **Confirmed** (`email_lookup`). gov_id hash N/A, the view redacts it |
| 20 | Agent can't CTAS / REQUIRE SSL / limits | **Confirmed.** CTAS → `INSERT, CREATE command denied`. No TLS → `ERROR 1045 Access denied` (generic, not "SSL required"). `MAX_QUERIES_PER_HOUR 2000 MAX_USER_CONNECTIONS 5` set. Server `require_secure_transport=OFF` (admin connects without TLS) |
| 21 | Session can undo `READ ONLY` | **Confirmed** |
| 22 | Enterprise Audit statements, `audit_log_read(bookmark)` | **Confirmed.** Filter functions return OK. Denied statements logged with status 3530/1227. Bookmark read only returns from the *last* event; use `{"start":{"timestamp":...}}`. `mysql.audit_log_filter` not readable |
| 23 | Python tool: instance principal + scoped secret policy; `ssl_ca` + `ssl_verify_identity=True` | Secret scoping **confirmed** (decoy → `404 NotAuthorizedOrNotFound`). **TLS as written fails:** `2026 (HY000): SSL connection error: ... certificate verify failed`. Default cert `CN=MySQL_Endpoint_Server`, no SAN. `VERIFY_CA` works |
| 24 | Regex / row cap / timeout | **Confirmed.** `MAX_EXECUTION_TIME` interrupts `SLEEP(10)`. Regex also rejects `WITH ...` and `/* */ SELECT` (false positives) |
| 25 | NSG blocks hosts outside app-nsg | **Confirmed.** `ERROR 2003 ... (110)` timeout |
| 26 | Firewall not on HeatWave | **Confirmed.** No firewall plugin/component. `audit_log` + `data_masking` plugins only |
| — | **Not in post:** NSG on a DB system needs `mysqldbsystem` resource-principal policies | Without them `CreateDbSystem` ends `FAILED` with empty `lifecycle-details`. OCI Audit: `CreateInternalVnic 404` by `mysql`. Fixed with the 2 statements in `infra/main.tf` (`oci_identity_policy.mysql_nsg`) |
| — | **Not in post:** changing `mysql_version` in Terraform | `# forces replacement` → destroy + create (data loss). Upgrade via Console/CLI instead |
| — | **Not in post:** Always Free rejects `backup_policy` | `Cannot specify backup policy with 'CreateDbSystem' operation for an Always Free DB system.` |
| — | HeatWave alternative that works | DEFINER views in `support_ai` with `mask_*` + agent granted only `support_ai.*` (`sql/36-hw-pattern.sql`). Agent sees `a***@example.com / XXXXXXXX0187 / REDACTED / XXXXXXXXXXXX4242`. Base tables denied. View definitions hidden (`SHOW VIEW` denied, `VIEW_DEFINITION` empty) |

## Phase 2 results: self-managed MySQL Enterprise 9.7.4-commercial (Docker, run 2026-11-14)

The `container-registry.oracle.com/mysql/enterprise-server:9.7` image is **amd64 only** (single-arch manifest), so it can't run on the A1 VM. It ran locally: `scripts/ee-10-setup.sh` + `scripts/ee-20-run.sh`. Docker network `10.0.2.0/24` puts the server at `.10` and the client at `.132`, so `'agent_ai'@'10.0.2.%'` matches as in the post. Same SQL files as phase 1.

| # | Claim | Result |
|---|---|---|
| setup | Install `install_component_object_policy.sql` + `masking_functions_install.sql` | **Works.** `masking_functions_install.sql`, audit and firewall scripts need `-D mysql` (`ERROR 1046 No database selected` otherwise). root gets `MANAGE_DATA_MASKING_POLICY` |
| 4 | Smoke test | **Works** on EE |
| 6 | Schema SQL as written (policies before `CREATE DATABASE`) | **Works.** Policies are global (`mysql.column_masking_policies` has no schema column) |
| 7 | Persona table | **Confirmed exactly.** agent: `a***@example.com / XXXXXXXX0187 / sha256 / XXXXXXXXXXXX4242`. tier2: clear email, rest masked. fraud: all clear. root (no WHEN role): masked (fail closed) |
| 8 | One `WHEN` branch only | **Confirmed:** `ERROR 6566: MASKING POLICY must have exactly one WHEN clause.` |
| 9 | `gen_rnd_*` / non-deterministic / column refs disallowed | **Partly wrong.** `gen_rnd_email()` is **accepted**. `RAND()` → `ERROR 6570 ... disallowed construct: rand`. Column ref → `ERROR 6571 ... may only reference its argument 'v'`. `@x` → `ERROR 6570`. Inverted CASE accepted. Non-string column + `mask_inner` → `ERROR 1123 ... type mismatch` at CREATE TABLE |
| 10 | Indexed / unique / generated / CHECK / histogram | **Confirmed**, `ERROR 6572` for each ("cannot have a MASKING POLICY and have an index / be referenced by a generated column / by a CHECK constraint"). Histogram: `The column 'email' has a MASKING POLICY.` |
| 11 | `MODIFY` / `CHANGE` without `MASKING POLICY` drops it | **Confirmed** for both. Data reads in clear immediately, `SHOW CREATE TABLE` shows no policy |
| 12 | CTAS by a privileged user copies clear text, no policy | **Confirmed** for fraud_an CTAS; agent with `support.*` reads clear `customers_backup`. CTAS by a non-privileged admin copies **masked** values (also no policy) |
| 13 | DEFINER view by privileged owner unmasks for the reader | **Confirmed.** Agent via `v_cust_definer` (definer fraud_an) sees clear email/phone/PAN. INVOKER view stays masked |
| 14 | Dangling reference allowed; dropped policy makes column inaccessible | **Confirmed.** `ERROR 6561: MASKING POLICY component error: Failed to read specific entry from mysql.column_masking_policies table.` Other columns readable. Re-CREATE restores |
| 15 | Collation issues | **Not reproduced.** latin1, ascii, varbinary, utf8mb4_unicode_ci columns all mask fine |
| 16 | `mysql.column_masking_policies` | Exists. Agent → `SELECT command denied`. `information_schema.COLUMNS.EXTRA` shows `MASKING POLICY` to the agent, and `SHOW CREATE TABLE` shows the policy names |
| 17 | SET ROLE / ALTER / DROP POLICY denied | **Confirmed** (3530 / 1142 / 1227) |
| 18 | Predicates evaluated on masked expression | **Confirmed.** WHERE (=, LIKE, SUBSTRING), JOIN, IN-subquery, ORDER BY, GROUP BY, derived tables, CTE, UNION, JSON_OBJECT, HEX/CAST all operate on the masked value. `LENGTH()` returns the masked length |
| 19 | Hash confirmation + lookup work | **Confirmed.** `gov_id = SHA2('123-45-6789',256)` → 1042 |
| 20 | Agent CTAS / INTO OUTFILE / no TLS | Denied / denied (`FILE`) / `ERROR 1045` |
| 21 | Session can undo READ ONLY | **Confirmed** |
| 22 | Audit | Filter functions OK. `audit_log_read()` → **`ERROR 3200 ... JSON logging must be enabled`** on default self-managed (`audit_log_format=NEW`). After `SET PERSIST_ONLY audit_log_format=JSON` + restart, all agent statements are logged with error codes |
| 26 | Firewall procedures | **Not validated.** `sp_set_firewall_group_mode` → `FIREWALL_ADMIN privilege is required` even after granting it (likely the procedures' definer). Not in the brief |

## Screenshots

| File | What |
|---|---|
| `MySQL_DDM_01..10.png` | Terminal, generated by `scripts/ss_build.py` (ANSI in `screenshots/ansi/`) rendered with `freeze --language ansi --window --theme dracula --font.size 14 --padding 24`, resized to 1600px. EE shots run live against the containers; HeatWave shots reuse verbatim `results/` output |
