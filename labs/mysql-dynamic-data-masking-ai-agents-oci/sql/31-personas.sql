-- Post section "What each persona sees": same row, one session per persona
SELECT CURRENT_USER(), CURRENT_ROLE();
SELECT c.full_name, c.email, c.phone, c.gov_id, p.pan
FROM support.customers c JOIN support.payment_methods p ON p.customer_id = c.id
WHERE c.id = 1042;
