-- Rebinding to a different destination requires disconnecting first.
insert into wiki.source as s (scope, server, kind, owner_id, place, minutes)
values ($1, $2, $3, $4, $5, $6)
on conflict (scope, server, kind) do update
set owner_id = excluded.owner_id, minutes = excluded.minutes,
    lease = s.lease + ((s.owner_id, s.minutes) <> (excluded.owner_id, excluded.minutes))::int,
    available_at = case when (s.owner_id, s.minutes) <> (excluded.owner_id, excluded.minutes)
                        then clock_timestamp() else s.available_at end
where s.place = excluded.place;
