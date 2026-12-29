-- Membership does not depend on whether the key still works.
select session_id from api_keys.session where session_id = any($1::text[]);
