USE support;
ALTER TABLE customers MODIFY email VARCHAR(254);
SELECT id, email FROM customers WHERE id = 1042;
