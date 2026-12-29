-- Whether a post brings the answer of a turn: that of the message that opened it,
-- or one of a message that it took in earlier. A run that joined brings nothing.
select exists (
  select 1 from mattermost.post
  where session_id = $1
    and (sequence = $2
      or (sequence = any($3::bigint[]) and post_id not like 'run-%'))
) as brought;
