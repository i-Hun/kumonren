-- The newest question of each of these turns that still takes an answer.
select distinct on (turn_id) turn_id, question_id, text
from questions.question
where turn_id = any($1::text[])
  and answer is null
  and expires_at > clock_timestamp()
order by turn_id, created_at desc;
