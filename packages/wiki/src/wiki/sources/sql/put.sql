insert into wiki.source_item (source_id, item, revision, title, body, url)
values ($1, $2, $3, $4, $5, $6)
on conflict (source_id, item) do update set revision = excluded.revision,
  title = excluded.title, body = excluded.body, url = excluded.url;
