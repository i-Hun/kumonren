-- The newest question of the turn that still takes an answer.
select question_id
from questions.question
where turn_id = $1 and answer is null and expires_at > clock_timestamp()
order by created_at desc
limit 1;
