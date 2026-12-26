-- WhatsApp said after it took a message that it did not deliver it. It names the
-- account by its id (`$1`) or by its number (`$2`).
update mattermost.whatsapp_chat set
  held = $3,
  held_ms = (extract(epoch from clock_timestamp()) * 1000)::bigint
where channel_id = $1 or (phone <> '' and phone = $2);
