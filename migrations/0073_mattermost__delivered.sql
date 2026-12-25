-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.

-- Telegram delivers what people write as Slack does, so both keep it in one
-- table: an installation has one chat.
alter table mattermost.slack_post rename to delivered_post;
alter index mattermost.slack_post_channel rename to delivered_post_channel;

-- Telegram delivers the files of one message as several. It is read from this
-- time on, when no more of them are expected. 0 for a message that is whole.
alter table mattermost.delivered_post
  add column settles_ms bigint not null default 0;
