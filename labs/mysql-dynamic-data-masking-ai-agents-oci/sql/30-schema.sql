-- Post section "Building the schema and masking policies" + "The agent's account", VERBATIM (order included).
CREATE ROLE support_agent_ai, support_human_tier2, fraud_analyst;

-- Email: tier-2 humans and fraud see it; the agent sees v***@example.com
CREATE MASKING POLICY p_email(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst,support_human_tier2')
     THEN v
     ELSE CONCAT(LEFT(v, 1), '***@', SUBSTRING_INDEX(v, '@', -1))
END;

-- Phone: only fraud sees it; everyone else gets the last 4 digits
CREATE MASKING POLICY p_phone(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE mask_inner(v, 0, 4) END;

-- PAN: only fraud sees it; mask_pan keeps the last 4
CREATE MASKING POLICY p_pan(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE mask_pan(v) END;

-- Government ID: only fraud sees it; everyone else gets a SHA-256 hash
CREATE MASKING POLICY p_govid(v)
CASE WHEN CURRENT_ROLE_IN('fraud_analyst') THEN v ELSE sha2(v, 256) END;

CREATE DATABASE support;
USE support;

CREATE TABLE customers (
  id            BIGINT PRIMARY KEY,
  full_name     VARCHAR(120),
  email         VARCHAR(254) MASKING POLICY p_email,   -- deliberately NOT indexed
  email_lookup  CHAR(64) NOT NULL,                     -- SHA2(LOWER(email), 256)
  phone         VARCHAR(32)  MASKING POLICY p_phone,
  gov_id        VARCHAR(64)  MASKING POLICY p_govid,
  country       CHAR(2),
  UNIQUE KEY uk_email_lookup (email_lookup)
);

CREATE TABLE payment_methods (
  id           BIGINT PRIMARY KEY,
  customer_id  BIGINT,
  pan          VARCHAR(19) MASKING POLICY p_pan,
  brand        VARCHAR(16),
  exp_month    TINYINT,
  exp_year     SMALLINT
);

CREATE TABLE orders (
  id           BIGINT PRIMARY KEY,
  customer_id  BIGINT,
  status       VARCHAR(20),
  total        DECIMAL(10,2),
  created_at   DATETIME
);

CREATE TABLE support_tickets (
  id           BIGINT PRIMARY KEY,
  customer_id  BIGINT,
  order_id     BIGINT,
  subject      VARCHAR(200),
  body         TEXT,
  status       VARCHAR(20)
);

CREATE USER 'agent_ai'@'10.0.2.%'
  IDENTIFIED BY '@AGENT_PWD@'
  REQUIRE SSL
  WITH MAX_QUERIES_PER_HOUR 2000
       MAX_USER_CONNECTIONS 5;

GRANT SELECT ON support.* TO support_agent_ai;
GRANT support_agent_ai TO 'agent_ai'@'10.0.2.%';
SET DEFAULT ROLE support_agent_ai TO 'agent_ai'@'10.0.2.%';

-- humans, for comparison
GRANT SELECT ON support.* TO support_human_tier2, fraud_analyst;

-- ---- lab-only from here: human persona accounts + where policies ended up ----
CREATE USER 'tier2_rep'@'%' IDENTIFIED BY '@TIER2_PWD@' REQUIRE SSL;
GRANT support_human_tier2 TO 'tier2_rep'@'%';
SET DEFAULT ROLE support_human_tier2 TO 'tier2_rep'@'%';
CREATE USER 'fraud_an'@'%' IDENTIFIED BY '@FRAUD_PWD@' REQUIRE SSL;
GRANT fraud_analyst TO 'fraud_an'@'%';
SET DEFAULT ROLE fraud_analyst TO 'fraud_an'@'%';

SHOW CREATE TABLE support.customers;
SELECT * FROM mysql.column_masking_policies;
SHOW CREATE USER 'agent_ai'@'10.0.2.%';
