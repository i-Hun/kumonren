-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- One row after a database was restored: no post written before `floor_ms` is
-- read again. `served` says that the bot has read since, so that a later
-- restore moves the floor and a mere repeat does not.
create table mattermost.restored (
  only_row boolean primary key default true check (only_row),
  floor_ms bigint not null,
  served boolean not null default false
);
