-- As if the key were so many seconds older, its last request too.
update api_keys.program_key
set
  expires_at = expires_at - make_interval(secs => $2),
  used_at = used_at - make_interval(secs => $2)
where id = $1;
