-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- A shared mention waits for intake independently of the recent posts kept for context.
create table mattermost.pushed_mention (
  request_id text primary key,
  room_id text not null,
  root_id text not null,
  topic_id text not null,
  reply_id text not null,
  parent_id text not null,
  sender_id text not null,
  body text not null,
  written_ms bigint not null,
  telegram boolean not null
);

create index pushed_mention_room on mattermost.pushed_mention (room_id);

-- Telegram does not offer a history endpoint for the bot to read the thread.
create table mattermost.telegram_recent (
  room_id text not null,
  topic_id text not null,
  root_id text not null,
  post_id bigint not null,
  parent_id bigint not null,
  sender_id text not null,
  author text not null,
  body text not null,
  written_ms bigint not null,
  primary key (room_id, post_id)
);

create index telegram_recent_thread on mattermost.telegram_recent
  (room_id, topic_id, root_id, written_ms desc, post_id desc);
create index telegram_recent_age on mattermost.telegram_recent (written_ms);
