-- Owner: packages/mattermost. What is about to be sent into a shared thread.
alter table mattermost.post
  add column sending_part integer not null default 0,
  add column sending_card text,
  add column sending_digest text;
