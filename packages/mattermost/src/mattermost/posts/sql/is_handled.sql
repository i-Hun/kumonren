-- Whether a post was handled before.
select exists (
  select 1 from mattermost.post where post_id = $1 and surface = $2
) as handled;
