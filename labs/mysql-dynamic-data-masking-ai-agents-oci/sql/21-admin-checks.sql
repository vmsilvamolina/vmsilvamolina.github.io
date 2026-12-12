-- Admin capabilities on the HeatWave DB system (post: "Prerequisites: the HeatWave version trap")
SELECT VERSION(), @@version_comment, CURRENT_USER();
SHOW GRANTS;
SELECT component_urn FROM mysql.component;
SELECT PLUGIN_NAME, PLUGIN_STATUS FROM information_schema.PLUGINS
 WHERE PLUGIN_NAME LIKE '%audit%' OR PLUGIN_NAME LIKE '%firewall%' OR PLUGIN_NAME LIKE '%mask%';
SHOW GLOBAL VARIABLES LIKE 'require_secure_transport';
SHOW GLOBAL VARIABLES LIKE 'audit_log%';

-- post's smoke test, verbatim
CREATE DATABASE IF NOT EXISTS ddm_smoke;
USE ddm_smoke;
CREATE MASKING POLICY IF NOT EXISTS ddm_smoke_p(v)
  CASE WHEN CURRENT_USER_IN('nobody') THEN v ELSE mask_inner(v, 1, 1) END;
DROP MASKING POLICY ddm_smoke_p;
DROP DATABASE ddm_smoke;

-- gatekeepers
SELECT CURRENT_ROLE_IN('nobody'), CURRENT_USER_IN('admin');

-- functions the post lists as supported on OCI
SELECT mask_pan('4111111111114242')          AS mask_pan,
       mask_pan_relaxed('4111111111114242')  AS mask_pan_relaxed,
       mask_inner('abcdefgh', 1, 1)          AS mask_inner,
       mask_outer('abcdefgh', 1, 1)          AS mask_outer,
       mask_ssn('909-63-6922')               AS mask_ssn;
SELECT gen_range(1, 10), gen_rnd_email(), gen_rnd_ssn(), gen_rnd_us_phone();
-- functions the post lists as NOT supported
SELECT gen_rnd_pan();
SELECT gen_dictionary('x');
SELECT masking_dictionary_term_add('x', 'y');
SELECT gen_blocklist('a', 'x', 'y');
-- mask_inner on a phone, as used by p_phone
SELECT mask_inner('+59899120187', 0, 4);

SHOW TABLES FROM mysql LIKE '%mask%';
