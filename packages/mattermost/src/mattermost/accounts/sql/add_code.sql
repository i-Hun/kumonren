-- One open code for each person.
insert into mattermost.link_code (digest, person_id, expires_at)
values ($1, $2, clock_timestamp() + make_interval(secs => $3::int))
on conflict (person_id)
do update set digest = excluded.digest, expires_at = excluded.expires_at;
