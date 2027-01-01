-- The chat did not take what waits for this post: the card `$3`, or the answer
-- when it is empty. For how many seconds it has not. Time in which nothing was
-- tried does not count: a new count starts after a pause, longer than that of
-- a slow pass over many posts, and for another thing to send.
update mattermost.post
set failing_since = case
    when failed_at > clock_timestamp() - interval '15 minutes'
      and failing_card = $3 then failing_since
    else clock_timestamp()
  end,
  failed_at = clock_timestamp(),
  failing_card = $3
where post_id = $1 and surface = $2
returning extract(epoch from failed_at - failing_since)::bigint as seconds;
