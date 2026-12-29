-- Turns shared chats on or off. A repeat keeps the time.
insert into mattermost.sharing (only_row, enabled_since_ms)
values (
  true,
  case when $1::boolean
    then (extract(epoch from clock_timestamp()) * 1000)::bigint
  end)
on conflict (only_row) do update
set enabled_since_ms = case
  when $1::boolean
    then coalesce(mattermost.sharing.enabled_since_ms, excluded.enabled_since_ms)
end;
