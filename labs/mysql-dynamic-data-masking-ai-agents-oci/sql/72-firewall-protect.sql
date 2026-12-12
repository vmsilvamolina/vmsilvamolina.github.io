CALL mysql.sp_set_firewall_group_mode('fw_agent', 'PROTECTING');
SELECT * FROM performance_schema.firewall_group_allowlist WHERE NAME = 'fw_agent';
