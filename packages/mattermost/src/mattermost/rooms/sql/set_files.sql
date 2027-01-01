-- Whether the model reads the files of a mention in an allowed channel.
update mattermost.room set files = $2
where room_id = $1 and present and allowed_since_ms is not null
returning room_id;
