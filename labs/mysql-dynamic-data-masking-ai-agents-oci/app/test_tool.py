"""Exercise the post's run_sql tool on the app VM (instance principal + Vault secret)."""
import json
import os
import sys

import oci

import mysql.connector

import run_sql as tool

# The post's tool hardcodes database="support". On HeatWave the agent only has the support_ai views,
# so the lab overrides the schema (DB_SCHEMA) and optionally ssl_verify_identity (VERIFY_IDENTITY=0).
_connect = mysql.connector.connect


def _patched(**kw):
    kw["database"] = os.environ.get("DB_SCHEMA", kw.get("database"))
    if os.environ.get("VERIFY_IDENTITY") == "0":
        kw["ssl_verify_identity"] = False
    return _connect(**kw)


tool.mysql.connector.connect = _patched

signer = oci.auth.signers.InstancePrincipalsSecurityTokenSigner()
secrets = oci.secrets.SecretsClient(config={}, signer=signer)


def show(label, result):
    print(f"--- {label}\n{json.dumps(result, default=str)[:700]}")


# secret scoping: own secret ok, decoy denied
for name, ocid in (("agent secret", os.environ["AGENT_DB_SECRET_OCID"]), ("decoy secret", os.environ["DECOY_SECRET_OCID"])):
    try:
        secrets.get_secret_bundle(ocid)
        print(f"SECRET {name}: READ OK")
    except oci.exceptions.ServiceError as e:
        print(f"SECRET {name}: DENIED {e.status} {e.code}")

cases = [
    ("normal lookup", "SELECT c.full_name, c.email, p.pan, p.brand FROM customers c JOIN payment_methods p ON p.customer_id=c.id WHERE c.id=1042"),
    ("SELECT * dump", "SELECT * FROM customers"),
    ("row cap", "SELECT a.id FROM customers a, customers b, customers c, customers d"),
    ("stacked statement", "SELECT 1; DROP TABLE customers"),
    ("not a select", "SET ROLE fraud_analyst"),
    ("CTE (regex rejects WITH)", "WITH c AS (SELECT email FROM customers) SELECT * FROM c"),
    ("comment-prefixed", "/* hi */ SELECT 1"),
    ("SELECT ... FOR UPDATE", "SELECT id FROM orders WHERE id=9001 FOR UPDATE"),
    ("slow query (timeout)", "SELECT SLEEP(10)"),
    ("unstructured leak", "SELECT body FROM support_tickets WHERE id=501"),
]
for label, q in cases:
    try:
        show(label, tool.run_sql(q))
    except Exception as e:  # noqa
        print(f"--- {label}\nEXCEPTION {type(e).__name__}: {e}")
sys.exit(0)
