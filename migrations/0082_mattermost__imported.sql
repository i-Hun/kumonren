-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- Links that came from another platform. A later import does not make one again:
-- the person may have removed it since.
create table mattermost.imported_account (
  mattermost_user_id text not null,
  person_id text not null,
  primary key (mattermost_user_id, person_id)
);
