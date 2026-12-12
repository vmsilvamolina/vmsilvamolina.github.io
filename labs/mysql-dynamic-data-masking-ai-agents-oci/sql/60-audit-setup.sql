-- Post section "Turning on MySQL Enterprise Audit for the agent account", verbatim
SELECT audit_log_filter_set_filter('log_all', '{ "filter": { "log": true } }');
SELECT audit_log_filter_set_user('agent_ai@10.0.2.%', 'log_all');
SELECT * FROM mysql.audit_log_filter;
SELECT * FROM mysql.audit_log_user;
