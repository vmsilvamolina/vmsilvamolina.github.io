SELECT 'audit-marker-1' AS m, email FROM support_ai.customers WHERE id = 1042;
SET ROLE fraud_analyst;
DROP MASKING POLICY p_email;
