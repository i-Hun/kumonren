-- The account wrote: the bot may answer for 24 hours, and nothing is held back.
insert into mattermost.whatsapp_chat as kept (channel_id, phone, written_ms)
values ($1, $2, $3)
on conflict (channel_id) do update set
  phone = coalesce(nullif(excluded.phone, ''), kept.phone),
  written_ms = greatest(kept.written_ms, excluded.written_ms),
  held = case when excluded.written_ms > kept.written_ms then '' else kept.held end,
  held_ms = case
    when excluded.written_ms > kept.written_ms then 0
    else kept.held_ms
  end;
