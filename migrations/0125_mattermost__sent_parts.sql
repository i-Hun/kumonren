-- How many messages of a long result the chat already took, so that a later
-- pass goes on from there and repeats none of them.
alter table mattermost.post add column sent_parts integer not null default 0;
