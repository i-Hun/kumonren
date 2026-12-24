-- One key for a server and a person: a new one takes the place of the last.
insert into mcp_hub.person_key (server, person, url, sealed)
values ($1, $2, $3, $4)
on conflict (server, person) do update
set url = excluded.url,
  sealed = excluded.sealed,
  changed_at = clock_timestamp();
