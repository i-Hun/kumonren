-- The person has changed this in the web UI. An empty session is their settings.
insert into autonomy.change (person, session_id, web_at)
values ($1, $2, clock_timestamp())
on conflict (person, session_id) do update set web_at = excluded.web_at;
