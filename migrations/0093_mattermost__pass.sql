-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- The hub that reads the chat and sends to it now, so that two hubs send each
-- message once. One row at most, gone when its pass ends.
create table mattermost.pass (
  only_one boolean primary key default true check (only_one),
  holder text not null,
  until timestamptz not null
);
