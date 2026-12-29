insert into models.route_skip (request_id, route, position, reason, until_at)
values ($1, $2, $3, $4, nullif($5, '')::text::timestamptz)
on conflict (request_id, route) do update
set reason = excluded.reason, until_at = excluded.until_at;
