-- An imported message was written when the other platform got it, so the list
-- of conversations puts it at that time.
update sessions.message
set created_at = to_timestamp($3)
where session_id = $1 and sequence = $2;
