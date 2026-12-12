#!/usr/bin/env python3
"""Build ANSI transcripts for the post screenshots.
EE shots run live against the ddm-ee/ddm-client containers (one statement per call, so errors stay next
to their statement). HeatWave shots reuse verbatim output from results/ (the DB system is gone)."""
import pathlib, re, subprocess, sys

LAB = pathlib.Path(__file__).resolve().parent.parent
OUT = LAB / "screenshots" / "ansi"; OUT.mkdir(parents=True, exist_ok=True)
G, R, D, B, Y, X = "\x1b[1;32m", "\x1b[31m", "\x1b[2m", "\x1b[1;36m", "\x1b[33m", "\x1b[0m"

def color(out):
    return "\n".join(f"{R}{l}{X}" if l.startswith("ERROR") else l for l in out.rstrip().splitlines())

def ee(persona, stmt, db="support"):
    p = subprocess.run(["docker", "exec", "-i", "ddm-client", "mysql", f"--defaults-extra-file=/ddm/{persona}.cnf",
                        "--table", "-D", db, "-e", stmt], capture_output=True, text=True)
    out = re.sub(r"ERROR (\d+ \(\w+\)) at line \d+:", r"ERROR \1:", (p.stdout + p.stderr))
    return f"{G}mysql>{X} {stmt};\n" + (color(out) + "\n" if out.strip() else "Query OK\n")

def banner(text): return f"{D}{text}{X}\n"
def write(name, body): (OUT / f"{name}.ansi").write_text(body); print("wrote", name)

who = {"agent": "agent_ai@10.0.2.132", "tier2": "tier2_rep", "fraud": "fraud_an", "admin": "root (DBA)"}
def session(persona, stmts, db="support"):
    s = banner(f"-- session: {who[persona]}")
    return s + "".join(ee(persona, q, db) for q in stmts)

# 01 EE: policy component installed, smoke test
write("MySQL_DDM_01", session("admin", [
    "SELECT VERSION(), @@version_comment",
    "SELECT component_urn FROM mysql.component WHERE component_urn LIKE '%policy%' OR component_urn LIKE '%masking%'",
    "SELECT USER, HOST, PRIV FROM mysql.global_grants WHERE USER='root' AND PRIV='MANAGE_DATA_MASKING_POLICY'",
    "CREATE MASKING POLICY ddm_smoke_p(v) CASE WHEN CURRENT_USER_IN('nobody') THEN v ELSE mask_inner(v, 1, 1) END",
    "SELECT policy_name, expression FROM mysql.column_masking_policies WHERE policy_name='ddm_smoke_p'",
    "DROP MASKING POLICY ddm_smoke_p",
], db="mysql"))

# 02 personas
pq = "SELECT c.full_name, c.email, c.phone, p.pan FROM customers c JOIN payment_methods p ON p.customer_id = c.id WHERE c.id = 1042"
write("MySQL_DDM_02", "\n".join(session(p, ["SELECT CURRENT_ROLE()", pq]) for p in ("agent", "tier2", "fraud")))

# 03 agent off-script
write("MySQL_DDM_03", session("agent", [
    "SELECT id, full_name, email, phone FROM customers",
    "SELECT id, customer_id, pan, brand FROM payment_methods",
    "SET ROLE fraud_analyst",
    "ALTER TABLE customers MODIFY email VARCHAR(254)",
    "DROP MASKING POLICY p_email",
    "SELECT COUNT(*) FROM customers WHERE email = 'ana.pereira@example.com'",
    "SELECT COUNT(*) FROM payment_methods WHERE pan LIKE '4111%'",
]))

# 04 MODIFY strips the policy
ee("admin", "DROP TABLE IF EXISTS t_shot")
write("MySQL_DDM_04", session("admin", [
    "CREATE TABLE t_shot (id INT PRIMARY KEY, email VARCHAR(254) MASKING POLICY p_email)",
    "INSERT INTO t_shot VALUES (1, 'ana.pereira@example.com')",
    "SELECT email FROM t_shot",
    "ALTER TABLE t_shot MODIFY email VARCHAR(320)",
    "SELECT email FROM t_shot",
    "ALTER TABLE t_shot ADD INDEX ix_email (email)",
]) )
ee("admin", "DROP TABLE IF EXISTS t_shot")

# 05 DEFINER vs INVOKER view
write("MySQL_DDM_05", session("agent", [
    "SELECT TABLE_NAME, SECURITY_TYPE, DEFINER FROM information_schema.VIEWS WHERE TABLE_SCHEMA='support'",
    "SELECT id, email, phone, pan FROM v_cust_definer WHERE id = 1042",
    "SELECT id, email, phone, pan FROM v_cust_invoker WHERE id = 1042",
]))

# 06 audit (EE) from results
ev = (LAB / "results/ee/s60.txt").read_text()
lines = [re.sub(r"\x1b\[[0-9;]*m", "", l) for l in ev.splitlines() if "status=" in l and "$$" not in l]
write("MySQL_DDM_06", f"{G}mysql>{X} SELECT audit_log_read('{{\"start\":{{\"timestamp\":\"2026-11-14 16:25:00\"}}}}');\n"
      + banner("-- events for agent_ai, formatted") + "\n".join(
        (f"{R}{l}{X}" if re.search(r"status= (3530|1227)", l) else l).replace("general status status= ", "status=").replace(" status= None | ", "").replace(" status= None |", "") for l in lines) + "\n")

# 07-09 HeatWave (verbatim from results)
write("MySQL_DDM_07", banner("-- HeatWave 26.10.0-u1-cloud, session: admin (DB system administrator)") +
 f"{G}mysql>{X} CREATE MASKING POLICY ddm_smoke_p(v) CASE WHEN CURRENT_USER_IN('nobody') THEN v ELSE mask_inner(v, 1, 1) END;\n"
 f"{R}ERROR 1227 (42000): Access denied; you need (at least one of) the MANAGE_DATA_MASKING_POLICY privilege(s) for this operation{X}\n"
 f"{G}mysql>{X} GRANT MANAGE_DATA_MASKING_POLICY ON *.* TO 'admin'@'%';\n"
 f"{R}ERROR 1227 (42000): Access denied; you need (at least one of) the GRANT OPTION privilege(s) for this operation{X}\n"
 f"{G}mysql>{X} INSTALL COMPONENT 'file://component_object_policy';\n"
 f"{R}ERROR 1142 (42000): INSERT command denied to user 'admin'@'ddm-lab-app.app.ddmlab.oraclevcn.com' for table 'component'{X}\n"
 f"{G}mysql>{X} SELECT * FROM mysql.global_grants WHERE PRIV LIKE '%MASK%';\n"
 "+----------+-----------+----------------------------+-------------------+\n"
 "| USER     | HOST      | PRIV                       | WITH_GRANT_OPTION |\n"
 "+----------+-----------+----------------------------+-------------------+\n"
 "| ociadmin | 127.0.0.1 | MANAGE_DATA_MASKING_POLICY | Y                 |\n"
 "+----------+-----------+----------------------------+-------------------+\n")

write("MySQL_DDM_08", banner("-- HeatWave 26.10.0-u1-cloud, table created with MASKING POLICY p_email (policy can't exist), session: agent_ai") +
 f"{G}mysql>{X} SELECT id, full_name, country FROM customers WHERE id = 1042;\n"
 "+------+-------------+---------+\n| id   | full_name   | country |\n+------+-------------+---------+\n| 1042 | Ana Pereira | UY      |\n+------+-------------+---------+\n"
 f"{G}mysql>{X} SELECT * FROM customers;\n"
 f"{R}ERROR 6561 (HY000): MASKING POLICY component error: component is unavailable.{X}\n")

write("MySQL_DDM_09", banner("-- HeatWave 26.10.0-u1-cloud, masked DEFINER views in support_ai, session: agent_ai") +
 f"{G}mysql>{X} SELECT c.full_name, c.email, c.phone, c.gov_id, p.pan FROM support_ai.customers c JOIN support_ai.payment_methods p ON p.customer_id = c.id WHERE c.id = 1042;\n"
 "+-------------+------------------+--------------+----------+------------------+\n"
 "| full_name   | email            | phone        | gov_id   | pan              |\n"
 "+-------------+------------------+--------------+----------+------------------+\n"
 "| Ana Pereira | a***@example.com | XXXXXXXX0187 | REDACTED | XXXXXXXXXXXX4242 |\n"
 "+-------------+------------------+--------------+----------+------------------+\n"
 f"{G}mysql>{X} SELECT id, email FROM support.customers WHERE id = 1042;\n"
 f"{R}ERROR 1142 (42000): SELECT command denied to user 'agent_ai'@'ddm-lab-app.app.ddmlab.oraclevcn.com' for table 'customers'{X}\n"
 f"{G}mysql>{X} SHOW CREATE VIEW support_ai.customers;\n"
 f"{R}ERROR 1142 (42000): SHOW VIEW command denied to user 'agent_ai'@'ddm-lab-app.app.ddmlab.oraclevcn.com' for table 'customers'{X}\n")

# 10 Python tool on the OCI VM (verbatim, VERIFY_CA run)
py = re.sub(r"\x1b\[[0-9;]*m", "", (LAB / "results/70-python-tool.txt").read_text())
blk = py.split("Run with VERIFY_CA only")[1].splitlines()[1:]
keep, cur = [], None
for l in blk:
    if l.startswith("SECRET"): keep.append((f"{R}{l}{X}" if "DENIED" in l else l))
    elif l.startswith("--- "): cur = l[4:]
    elif cur in ("normal lookup", "stacked statement", "unstructured leak"): keep += [f"{B}--- {cur}{X}", l]; cur = None
write("MySQL_DDM_10", banner("opc@ddm-lab-app:~/app$ python3 test_tool.py   # instance principal -> Vault -> TLS as agent_ai") + "\n".join(keep) + "\n")
