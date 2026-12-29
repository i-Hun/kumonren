select server, kind, minutes,
  coalesce(to_char(last_success at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), '') as last_success,
  failed from wiki.source where scope = $1 order by server, kind;
