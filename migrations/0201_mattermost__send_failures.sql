-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.
-- Since when the chat does not take what waits for this post. Nothing is
-- rewritten: the column is empty.
alter table mattermost.post add column failing_since timestamptz;

-- The direct channel that an account wrote in last, and the posts of one
-- conversation.
create index post_account on mattermost.post
  (surface, mattermost_user_id, created_at desc);
create index post_session on mattermost.post (session_id, sequence)
  where session_id is not null;
