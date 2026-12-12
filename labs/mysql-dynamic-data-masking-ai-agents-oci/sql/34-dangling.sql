-- HeatWave: columns declared with MASKING POLICY but the policy can't exist
USE support;
SELECT id, full_name, country FROM customers WHERE id = 1042;
SELECT COUNT(*) FROM customers WHERE email LIKE 'ana%';
SELECT * FROM customers;
SELECT pan FROM payment_methods;
