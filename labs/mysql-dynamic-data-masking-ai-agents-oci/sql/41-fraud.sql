-- As fraud_an (holds fraud_analyst): CTAS + DEFINER vs INVOKER views
SELECT CURRENT_USER(), CURRENT_ROLE();
USE support;
SELECT 'fraud sees' AS step, id, email, phone, gov_id FROM customers WHERE id = 1042;
SELECT 'fraud sees 3-tier' AS step, pan FROM t_pan3;
CREATE TABLE customers_backup AS SELECT * FROM customers;
SHOW CREATE TABLE customers_backup;
CREATE SQL SECURITY DEFINER VIEW v_cust_definer AS
  SELECT c.id, c.email, c.phone, p.pan FROM customers c JOIN payment_methods p ON p.customer_id = c.id;
CREATE SQL SECURITY INVOKER VIEW v_cust_invoker AS
  SELECT c.id, c.email, c.phone, p.pan FROM customers c JOIN payment_methods p ON p.customer_id = c.id;
SELECT 'fraud via definer view' AS step, v_cust_definer.* FROM v_cust_definer WHERE id = 1042;
