-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- A direct message that Slack delivered and that was not handled yet. Slack
-- sends each message once it is written and lists nothing later, so it is kept
-- here until it is handled. `channel_id` of a message in a thread is
-- `<channel>:<thread>`.
create table mattermost.slack_post (
  post_id text primary key,
  channel_id text not null,
  user_id text not null,
  message text not null,
  -- The files of the message as JSON.
  files text not null,
  -- By the clock of the database.
  received_ms bigint not null
);

create index slack_post_channel on mattermost.slack_post (channel_id, received_ms);
