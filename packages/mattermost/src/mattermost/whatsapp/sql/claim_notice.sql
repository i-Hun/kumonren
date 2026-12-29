-- One template for one silence: the row comes back to the one who may send it.
update mattermost.whatsapp_chat set told_ms = written_ms
where channel_id = $1 and told_ms < written_ms
returning channel_id;
