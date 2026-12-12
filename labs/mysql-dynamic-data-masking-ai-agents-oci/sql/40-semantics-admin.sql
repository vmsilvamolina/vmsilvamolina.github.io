-- Post claims about policy grammar and schema gotchas. Run as admin (holds no unmasking role).
USE support;

-- [S1] Can more than one WHEN branch be used? (post: "couldn't confirm")
CREATE MASKING POLICY p_pan_3tier(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v
     WHEN CURRENT_ROLE_IN('support_human_tier2') THEN mask_pan_relaxed(v)
     ELSE mask_pan(v)
END;

-- [S2] gen_rnd_* inside a policy (post: "in my reading, ruled out")
CREATE MASKING POLICY p_rnd(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE gen_rnd_email() END;
-- [S2b] other non-deterministic
CREATE MASKING POLICY p_rand(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE CONCAT(v, RAND()) END;
-- [S2c] referencing a column
CREATE MASKING POLICY p_col(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE CONCAT(v, full_name) END;
-- [S2d] inverted CASE (mask in WHEN) is accepted?
CREATE MASKING POLICY p_inverted(v)
CASE WHEN CURRENT_ROLE_IN('support_agent_ai') THEN mask_inner(v, 0, 4) ELSE v END;
-- [S2e] user variable
CREATE MASKING POLICY p_uvar(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE CONCAT(v, @x) END;

-- [S3] where do policies live? (schema-scoped vs global)
SELECT * FROM mysql.column_masking_policies;
SHOW TABLES FROM mysql LIKE '%mask%';

-- [S4] indexed / unique column can't be masked
CREATE TABLE t_uniq (id INT PRIMARY KEY, email VARCHAR(254) MASKING POLICY p_email UNIQUE);
ALTER TABLE customers ADD INDEX ix_email (email);
-- [S5] generated column referencing a masked column
ALTER TABLE customers ADD COLUMN email_lc VARCHAR(254) AS (LOWER(email));
-- [S6] CHECK constraint on masked column
ALTER TABLE customers ADD CONSTRAINT chk_email CHECK (email LIKE '%@%');
-- [S7] histogram on masked column
ANALYZE TABLE customers UPDATE HISTOGRAM ON email;

-- [S8] MODIFY without MASKING POLICY removes the policy
CREATE TABLE t_mod (id INT PRIMARY KEY, email VARCHAR(254) MASKING POLICY p_email);
INSERT INTO t_mod VALUES (1, 'ana.pereira@example.com');
SELECT 'before MODIFY' AS step, email FROM t_mod;
ALTER TABLE t_mod MODIFY email VARCHAR(320);
SELECT 'after MODIFY (no policy restated)' AS step, email FROM t_mod;
SHOW CREATE TABLE t_mod;
ALTER TABLE t_mod MODIFY COLUMN email VARCHAR(320) MASKING POLICY p_email;
SELECT 'after MODIFY with MASKING POLICY' AS step, email FROM t_mod;
-- CHANGE too
ALTER TABLE t_mod CHANGE email email VARCHAR(320);
SELECT 'after CHANGE (no policy restated)' AS step, email FROM t_mod;

-- [S9] CTAS by admin (admin is NOT privileged in the policy -> copies masked values?)
CREATE TABLE customers_backup_admin AS SELECT * FROM customers;
SELECT 'CTAS by admin' AS step, id, email, phone, gov_id FROM customers_backup_admin WHERE id = 1042;
SHOW CREATE TABLE customers_backup_admin;

-- [S10] dangling policy reference
CREATE TABLE t_dangling (id INT PRIMARY KEY, v VARCHAR(20) MASKING POLICY p_does_not_exist);
INSERT INTO t_dangling VALUES (1, 'secret');
SELECT * FROM t_dangling;

-- [S11] drop a policy that a column uses
CREATE MASKING POLICY p_todrop(v) CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE mask_inner(v, 0, 2) END;
CREATE TABLE t_drop (id INT PRIMARY KEY, v VARCHAR(20) MASKING POLICY p_todrop);
INSERT INTO t_drop VALUES (1, 'secret-value');
SELECT 'before DROP' AS step, v FROM t_drop;
DROP MASKING POLICY p_todrop;
SELECT 'after DROP' AS step, v FROM t_drop;
SELECT 'after DROP, other column' AS step, id FROM t_drop;
CREATE MASKING POLICY p_todrop(v) CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE mask_inner(v, 0, 2) END;
SELECT 'after re-CREATE' AS step, v FROM t_drop;

-- [S12] collation: latin1 / binary columns with utf8mb4 mask functions
CREATE TABLE t_coll (id INT PRIMARY KEY,
  v_latin1 VARCHAR(32) CHARACTER SET latin1 MASKING POLICY p_phone,
  v_ascii  VARCHAR(32) CHARACTER SET ascii  MASKING POLICY p_phone,
  v_bin    VARBINARY(32) MASKING POLICY p_phone,
  v_ci     VARCHAR(32) COLLATE utf8mb4_unicode_ci MASKING POLICY p_email);
INSERT INTO t_coll VALUES (1, '+59899120187', '+59899120187', '+59899120187', 'ana@example.com');
SELECT * FROM t_coll;

-- [S13] non-string types
CREATE TABLE t_types (id INT PRIMARY KEY, n INT MASKING POLICY p_phone, d DATE MASKING POLICY p_phone);

-- [S14] persona table view from admin (admin holds none of the WHEN roles)
SELECT c.full_name, c.email, c.phone, c.gov_id, p.pan
FROM customers c JOIN payment_methods p ON p.customer_id = c.id WHERE c.id = 1042;

-- [S15] 3-tier policy on a copy, if S1 was accepted
CREATE TABLE t_pan3 (id INT PRIMARY KEY, pan VARCHAR(19) MASKING POLICY p_pan_3tier);
INSERT INTO t_pan3 VALUES (1, '4111111111114242');

SELECT * FROM mysql.column_masking_policies;
