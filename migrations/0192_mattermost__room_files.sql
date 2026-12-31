-- Owner: packages/mattermost. Whether the model reads the files of a mention in
-- a shared channel, and the files of a mention that waits.
alter table mattermost.room add column files boolean not null default false;
alter table mattermost.pushed_mention add column files text not null default '[]';
