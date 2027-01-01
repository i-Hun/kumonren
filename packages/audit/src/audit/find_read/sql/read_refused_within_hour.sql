-- Whether this refusal of somebody without a login is written since an hour ago.
select id from audit.action
where target = $1 and name = $2 and facts = $3 and actor = 'anonymous'
  and created_at > now() - interval '1 hour'
limit 1;
