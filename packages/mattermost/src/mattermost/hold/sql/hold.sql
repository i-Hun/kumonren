-- `is_new` is false when the bot said the same before: one statement decides it,
-- so nobody hears it twice. Another reason begins its own time.
insert into mattermost.hold as h (surface, channel_id, reason, seen_ms)
values ($1, $2, $3, $4)
on conflict (surface, channel_id) do update
set
  reason = excluded.reason,
  seen_ms = greatest(h.seen_ms, excluded.seen_ms),
  since = case
    when h.reason = excluded.reason then h.since
    else clock_timestamp()
  end
returning
  old.reason is distinct from new.reason as is_new,
  greatest(0, floor(extract(epoch from clock_timestamp() - new.since)))::integer
    as seconds;
