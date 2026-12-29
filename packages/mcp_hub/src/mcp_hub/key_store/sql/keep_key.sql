-- One key for a server: a new one takes the place of the last.
insert into mcp_hub.server_key (server, header, url, sealed, changed_by)
values ($1, $2, $3, $4, $5)
on conflict (server) do update
set header = excluded.header,
  url = excluded.url,
  sealed = excluded.sealed,
  changed_by = excluded.changed_by,
  changed_at = clock_timestamp();
