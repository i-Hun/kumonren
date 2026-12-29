-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- Teams takes an answer only at the server that delivered the message, and names
-- it with each activity. The id of a conversation does not fit the other tables.
create table mattermost.teams_conversation (
  channel_id text primary key,
  conversation_id text not null,
  service_url text not null
);
