-- Owner: packages/mattermost. Applied migrations are never edited; add a new file.
-- Since when the chat does not take what waits for this post, the last time that
-- it did not, and the card that it did not take, empty for the answer. Nothing
-- is rewritten: the columns are empty.
alter table mattermost.post
  add column failing_since timestamptz,
  add column failed_at timestamptz,
  add column failing_card text;

-- The direct channel that an account wrote in last, and the posts of one
-- conversation.
create index post_account on mattermost.post
  (surface, mattermost_user_id, created_at desc);
create index post_session on mattermost.post (session_id, sequence)
  where session_id is not null;
