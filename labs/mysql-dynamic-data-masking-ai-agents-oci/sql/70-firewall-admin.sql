-- Post section on Enterprise Firewall (self-managed only), procedures verbatim
CALL mysql.sp_set_firewall_group_mode('fw_agent', 'RECORDING');
CALL mysql.sp_firewall_group_enlist('fw_agent', 'agent_ai@10.0.2.%');
