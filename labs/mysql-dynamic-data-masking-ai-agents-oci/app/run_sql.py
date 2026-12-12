# Verbatim copy of the run_sql tool from the post (extracted by the lab).
import base64
import json
import os
import re

import mysql.connector
import oci

SECRET_OCID = os.environ["AGENT_DB_SECRET_OCID"]
DB_PRIVATE_IP = os.environ["DB_PRIVATE_IP"]
CA_BUNDLE = "/etc/ssl/heatwave-ca.pem"

# Instance principal: no API keys on disk. Use a resource principal on OCI Functions.
signer = oci.auth.signers.InstancePrincipalsSecurityTokenSigner()
secrets = oci.secrets.SecretsClient(config={}, signer=signer)


def _db_password() -> str:
    bundle = secrets.get_secret_bundle(SECRET_OCID)
    content = bundle.data.secret_bundle_content.content
    return base64.b64decode(content).decode()


SINGLE_SELECT = re.compile(r"^\s*SELECT\b", re.IGNORECASE)


def run_sql(query: str, max_rows: int = 50) -> dict:
    """Execute one read-only SELECT as agent_ai. Masking happens server-side."""
    stripped = query.strip().rstrip(";")
    if not SINGLE_SELECT.match(stripped) or ";" in stripped:
        return {"error": "only a single SELECT statement is allowed"}

    cnx = mysql.connector.connect(
        host=DB_PRIVATE_IP,
        user="agent_ai",
        password=_db_password(),
        database="support",
        ssl_ca=CA_BUNDLE,
        ssl_verify_identity=True,
        connection_timeout=5,
    )
    try:
        cur = cnx.cursor(dictionary=True)
        cur.execute("SET SESSION TRANSACTION READ ONLY")
        cur.execute("SET SESSION MAX_EXECUTION_TIME = 3000")
        cur.execute(stripped)
        rows = cur.fetchmany(max_rows + 1)
        # These rows are already masked by MySQL. This is the ONLY data
        # that will ever reach the model's context window.
        return {"rows": rows[:max_rows], "truncated": len(rows) > max_rows}
    except mysql.connector.Error as exc:
        return {"error": f"{exc.errno}: {exc.msg}"}
    finally:
        cnx.close()


TOOLS = [{
    "name": "run_sql",
    "description": "Run one read-only SELECT against the support schema "
                   "(customers, payment_methods, orders, support_tickets).",
    "parameters": {
        "type": "object",
        "properties": {"query": {"type": "string"}},
        "required": ["query"],
    },
}]


def agent_turn(llm, messages: list) -> list:
    """Generic tool loop. `llm.chat` is a stand-in for your provider's SDK."""
    while True:
        reply = llm.chat(messages=messages, tools=TOOLS)
        messages.append(reply.as_message())
        if not reply.tool_calls:
            return messages
        for call in reply.tool_calls:
            result = run_sql(**call.arguments) if call.name == "run_sql" \
                else {"error": "unknown tool"}
            messages.append({
                "role": "tool",
                "tool_call_id": call.id,
                "content": json.dumps(result, default=str),
            })
