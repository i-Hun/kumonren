-- `is_new` is false when the bot said the same before: one statement decides it,
-- so nobody hears it twice.
insert into mattermost.hold as h (channel_id, reason, seen_ms)
values ($1, $2, $3)
on conflict (channel_id) do update
set reason = excluded.reason, seen_ms = greatest(h.seen_ms, excluded.seen_ms)
returning old.reason is distinct from new.reason as is_new;
