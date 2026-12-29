-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- One row after a database was restored: no post written before `floor_ms` is
-- read again.
create table mattermost.restored (
  only_row boolean primary key default true check (only_row),
  floor_ms bigint not null
);
