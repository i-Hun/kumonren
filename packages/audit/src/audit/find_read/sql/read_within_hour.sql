select id from audit.action
where target = $2 and actor = $1 and name = $4 and facts = $3
  and outcome = 'allowed' and created_at > now() - interval '1 hour'
limit 1;
