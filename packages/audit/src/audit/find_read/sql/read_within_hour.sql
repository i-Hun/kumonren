select id from audit.action
where target = $2 and actor = $1 and name = 'data.read' and facts = $3
  and created_at > now() - interval '1 hour'
limit 1;
