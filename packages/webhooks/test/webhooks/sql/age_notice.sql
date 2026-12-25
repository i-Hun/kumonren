update webhooks.notice
set created_at = created_at - make_interval(secs => $3)
where key_id = $1 and number = $2;
