-- A message of the bot waits for the account to write. The time is that of the
-- first one.
update mattermost.whatsapp_chat set
  held = 'reply_window',
  held_ms = case
    when held = 'reply_window' then held_ms
    else (extract(epoch from clock_timestamp()) * 1000)::bigint
  end
where channel_id = $1;
