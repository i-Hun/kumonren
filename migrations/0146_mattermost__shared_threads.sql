-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.
-- Threads of a channel that a team shares with the bot.

-- One row. Shared chats are off while there is no time: mentions written before
-- it are never answered.
create table mattermost.sharing (
  only_row boolean primary key default true check (only_row),
  enabled_since_ms bigint
);

-- A channel that the chat reports the bot as a member of. It is read only while
-- an administrator allows it.
create table mattermost.room (
  room_id text primary key,
  name text not null,
  private boolean not null,
  present boolean not null default true,
  allowed_since_ms bigint,
  team_id text
);

-- The conversation of one sender in one thread. A conversation that has a row
-- here is shared from its first message on.
create table mattermost.thread (
  session_id text primary key,
  room_id text not null,
  root_id text not null,
  person_id text not null,
  unique (room_id, root_id, person_id)
);

create function mattermost.refuse_change() returns trigger
language plpgsql as $$
begin
  raise exception 'a shared conversation cannot change';
end
$$;

create trigger thread_is_immutable
before update on mattermost.thread
for each row execute function mattermost.refuse_change();
