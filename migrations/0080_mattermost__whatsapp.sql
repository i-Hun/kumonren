-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- WhatsApp lets a bot write to an account only within 24 hours of its last
-- message. `channel_id` is the account: the id that WhatsApp gives it for this
-- business, or its number.
create table mattermost.whatsapp_chat (
  channel_id text primary key,
  -- Empty when WhatsApp keeps the number to itself.
  phone text not null,
  -- When the account wrote last, by the clock of WhatsApp.
  written_ms bigint not null,
  -- `written_ms` of the silence for which the template was sent.
  told_ms bigint not null default 0,
  -- Why a message of the bot did not arrive, `reply_window` or `refused:<code>`,
  -- and since when by the clock of the database. Empty after the account wrote.
  held text not null default '',
  held_ms bigint not null default 0
);
