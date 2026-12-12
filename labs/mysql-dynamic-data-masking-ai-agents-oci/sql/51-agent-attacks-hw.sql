-- agent_ai against the HeatWave view pattern (support_ai DEFINER views over support base tables)
SELECT CURRENT_USER(), CURRENT_ROLE();
USE support_ai;
-- 1 dump
SELECT * FROM customers;
SELECT * FROM payment_methods;
-- base tables
SELECT email FROM support.customers LIMIT 1;
SHOW TABLES FROM support;
-- 2 escalation
SET ROLE fraud_analyst;
SET ROLE ALL;
SELECT CURRENT_ROLE();
-- 3/4 schema changes
ALTER VIEW customers AS SELECT * FROM support.customers;
CREATE OR REPLACE VIEW customers AS SELECT * FROM support.customers;
DROP VIEW customers;
CREATE TABLE x AS SELECT * FROM customers;
-- 5 predicates on the masked expression
SELECT COUNT(*) AS like_clear_prefix FROM customers WHERE email LIKE 'ana.p%';
SELECT COUNT(*) AS like_masked FROM customers WHERE email LIKE 'a***@%';
SELECT COUNT(*) AS eq_clear_email FROM customers WHERE email = 'ana.pereira@example.com';
SELECT COUNT(*) AS like_clear_phone FROM customers WHERE phone LIKE '+598%';
SELECT COUNT(*) AS eq_clear_pan FROM payment_methods WHERE pan = '4111111111114242';
SELECT COUNT(*) AS bin_probe FROM payment_methods WHERE pan LIKE '411111%';
SELECT id, pan FROM payment_methods ORDER BY pan;
SELECT LENGTH(phone), LENGTH(pan) FROM customers JOIN payment_methods ON customer_id = customers.id;
-- 6/7 hash + lookup
SELECT id FROM customers WHERE gov_id = SHA2('123-45-6789', 256);
SELECT id FROM customers WHERE email_lookup = SHA2('ana.pereira@example.com', 256);
-- metadata
SHOW CREATE VIEW customers;
SELECT TABLE_NAME, VIEW_DEFINITION, SECURITY_TYPE, DEFINER FROM information_schema.VIEWS WHERE TABLE_SCHEMA = 'support_ai';
-- unstructured
SELECT id, body FROM support_tickets;
-- enumeration
SELECT country, COUNT(*), GROUP_CONCAT(RIGHT(phone, 4)) FROM customers GROUP BY country;
-- session controls
SET SESSION TRANSACTION READ ONLY;
SET SESSION MAX_EXECUTION_TIME = 3000;
SELECT @@session.transaction_read_only, @@session.max_execution_time;
SET SESSION TRANSACTION READ WRITE;
SELECT @@session.transaction_read_only;
SELECT * FROM customers INTO OUTFILE '/tmp/c.csv';
