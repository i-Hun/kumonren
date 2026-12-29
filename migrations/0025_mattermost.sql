-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.
create schema mattermost;

-- A one-time code that links a Mattermost account to a person. Only its digest
-- is kept.
create table mattermost.link_code (
  digest text primary key check (digest ~ '^[0-9a-f]{64}$'),
  person_id text not null unique,
  expires_at timestamptz not null
);

-- One Mattermost account for one person.
create table mattermost.account (
  mattermost_user_id text primary key,
  person_id text not null unique,
  linked_at timestamptz not null default clock_timestamp()
);

-- A post that was handled. One that opened a message keeps where its result is,
-- and the last card that was shown for it.
create table mattermost.post (
  post_id text primary key,
  channel_id text not null,
  mattermost_user_id text not null,
  person_id text,
  session_id text,
  sequence integer,
  approval_id text,
  action_digest text,
  done_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  constraint message_is_whole check (
    num_nulls(person_id, session_id, sequence) in (0, 3)
  )
);

create index post_pending on mattermost.post (created_at)
  where done_at is null;
create index post_card on mattermost.post (mattermost_user_id, channel_id)
  where approval_id is not null;

-- How far a direct channel was read, in milliseconds of Mattermost.
create table mattermost.channel (
  channel_id text primary key,
  cursor_ms bigint not null
);
