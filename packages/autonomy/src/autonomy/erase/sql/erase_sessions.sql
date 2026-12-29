with changes as (
  delete from autonomy.change where session_id = any($1::text[])
)
delete from autonomy.conversation where session_id = any($1::text[]);
