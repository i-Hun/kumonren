-- Whether the card of a shared turn waits for the yes of its sender.
alter table mattermost.room add column approval boolean not null default false;

-- The one card that waits in the thread conversation of a sender. It is answered
-- only after the chat accepted the message that shows it: `sending` is kept
-- before that message is sent, `shown_at` once the chat took it.
create table mattermost.pending_card (
  session_id text primary key
    references mattermost.thread (session_id) on delete cascade,
  room_id text not null,
  turn_id text not null,
  team_id text not null,
  title text not null,
  description text not null,
  made_at timestamptz not null default statement_timestamp(),
  sending boolean not null default false,
  shown_at timestamptz
);
