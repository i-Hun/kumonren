-- Stores a question once. The same call at the same moment waits here and then
-- inserts nothing; the caller compares it with the stored row.
insert into questions.question (
  question_id,
  turn_id,
  text,
  options,
  fallback,
  expires_at
)
values (
  $1, $2, $3, $4, $5,
  clock_timestamp() + $6::int * interval '1 second'
)
on conflict (question_id) do nothing;
