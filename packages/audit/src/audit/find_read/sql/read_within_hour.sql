select id from audit.action
where target = $2 and actor = $1 and name = 'data.read'
  and created_at > clock_timestamp() - interval '1 hour'
limit 1;
