-- The journals of these turns, with every text in them.
with parts as (
  delete from history.text_part where turn_id = any($1::text[])
),
events as (
  delete from history.event where turn_id = any($1::text[])
)
delete from history.turn where turn_id = any($1::text[]);
