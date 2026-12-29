-- Whether somebody wrote into this session after it was imported: a message
-- whose request key is not one of an import.
select exists (
  select 1 from sessions.message
  where session_id = $1 and not starts_with(request_key, $2)
) as written;
