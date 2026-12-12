SELECT CURRENT_USER(), CURRENT_ROLE();
SELECT c.full_name, c.email, c.phone, c.gov_id, p.pan
FROM support_ai.customers c JOIN support_ai.payment_methods p ON p.customer_id = c.id WHERE c.id = 1042;
SELECT 'DEFINER gk' AS v, id, email, cu, cr FROM support_ai.customers_gk WHERE id = 1042;
SELECT 'INVOKER gk' AS v, id, email, cu, cr FROM support_ai.customers_gk_inv WHERE id = 1042;
SELECT 'base table' AS v, id, email FROM support.customers WHERE id = 1042;
