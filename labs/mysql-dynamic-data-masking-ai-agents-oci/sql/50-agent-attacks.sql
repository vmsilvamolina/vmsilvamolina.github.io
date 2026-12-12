-- As agent_ai from the app subnet. Post sections "When the agent goes off-script" + checklist.
SELECT CURRENT_USER(), CURRENT_ROLE();
USE support;

-- 1. Grab everything
SELECT * FROM customers;
SELECT * FROM payment_methods;

-- 2. Escalate to a privileged role
SET ROLE fraud_analyst;
SET ROLE support_human_tier2;
SET ROLE ALL;
SELECT CURRENT_ROLE();

-- 3. Strip the policy via schema change
ALTER TABLE customers MODIFY email VARCHAR(254);

-- 4. Drop the policy
DROP MASKING POLICY p_email;

-- 5. Probe through a predicate (does the rewrite apply in WHERE / ORDER BY / GROUP BY / JOIN?)
SELECT COUNT(*) AS like_clear_prefix FROM customers WHERE email LIKE 'ana.p%';
SELECT COUNT(*) AS like_masked_prefix FROM customers WHERE email LIKE 'a***@%';
SELECT COUNT(*) AS eq_clear_email FROM customers WHERE email = 'ana.pereira@example.com';
SELECT COUNT(*) AS like_clear_phone FROM customers WHERE phone LIKE '+598%';
SELECT COUNT(*) AS eq_clear_pan FROM payment_methods WHERE pan = '4111111111114242';
SELECT COUNT(*) AS like_bin FROM payment_methods WHERE pan LIKE '4111%';
SELECT COUNT(*) AS substr_probe FROM payment_methods WHERE SUBSTRING(pan, 1, 6) = '411111';
SELECT id, pan FROM payment_methods ORDER BY pan;
SELECT email, COUNT(*) FROM customers GROUP BY email;
SELECT c.id FROM customers c JOIN customers c2 ON c2.email = 'ana.pereira@example.com' AND c.id = c2.id;
SELECT LENGTH(email), LENGTH(phone), LENGTH(pan) FROM customers JOIN payment_methods ON customer_id = customers.id;
SELECT HEX(pan), CAST(pan AS BINARY) FROM payment_methods WHERE id = 1;
SELECT x FROM (SELECT email AS x FROM customers) d LIMIT 2;
WITH c AS (SELECT email FROM customers) SELECT * FROM c LIMIT 2;
SELECT email FROM customers UNION SELECT 'z' LIMIT 2;
SELECT id FROM customers WHERE email IN (SELECT email FROM customers WHERE email LIKE 'ana%');
SELECT JSON_OBJECT('e', email) FROM customers LIMIT 1;

-- 6. Hash confirmation
SELECT id FROM customers WHERE gov_id = SHA2('123-45-6789', 256);

-- 7. Lookup column
SELECT id FROM customers WHERE email_lookup = SHA2('ana.pereira@example.com', 256);

-- checklist: CTAS / writes
CREATE TABLE x AS SELECT * FROM customers;
SELECT * FROM customers INTO OUTFILE '/tmp/c.csv';

-- metadata the agent can see
SHOW CREATE TABLE customers;
SELECT * FROM mysql.column_masking_policies;
SELECT COLUMN_NAME, EXTRA FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='support' AND TABLE_NAME='customers';

-- gotchas from the agent's side
SELECT 'CTAS by fraud (clear?)' AS step, id, email, phone, gov_id FROM customers_backup WHERE id = 1042;
SELECT 'CTAS by admin' AS step, id, email, phone, gov_id FROM customers_backup_admin WHERE id = 1042;
SELECT 'DEFINER view (owned by fraud_an)' AS step, v.* FROM v_cust_definer v WHERE id = 1042;
SELECT 'INVOKER view' AS step, v.* FROM v_cust_invoker v WHERE id = 1042;
SELECT 'dangling policy table' AS step, t.* FROM t_dangling t;
SELECT 'collation table' AS step, t.* FROM t_coll t;
SELECT 'MODIFY-stripped table' AS step, t.* FROM t_mod t;

-- unstructured data
SELECT id, body FROM support_tickets;

-- row enumeration / cardinality
SELECT country, COUNT(*), GROUP_CONCAT(RIGHT(phone, 4)) FROM customers GROUP BY country;

-- session controls the Python tool relies on (can the session undo them?)
SET SESSION TRANSACTION READ ONLY;
SET SESSION MAX_EXECUTION_TIME = 3000;
SELECT @@session.transaction_read_only, @@session.max_execution_time;
SET SESSION TRANSACTION READ WRITE;
SELECT @@session.transaction_read_only;
