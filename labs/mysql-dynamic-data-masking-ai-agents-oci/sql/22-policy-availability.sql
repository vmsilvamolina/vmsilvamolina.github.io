-- Can the HeatWave admin obtain MANAGE_DATA_MASKING_POLICY or install the policy component?
SHOW PRIVILEGES;
GRANT MANAGE_DATA_MASKING_POLICY ON *.* TO 'admin'@'%';
SHOW GRANTS FOR 'administrator'@'%';
INSTALL COMPONENT 'file://component_masking';
INSTALL COMPONENT 'file://component_object_policy';
SELECT * FROM mysql.global_grants WHERE PRIV LIKE '%MASK%';
