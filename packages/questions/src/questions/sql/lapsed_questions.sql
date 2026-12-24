-- The questions for which this turn heard that nobody answered, oldest first.
select text, fallback
from questions.question
where turn_id = $1 and lapsed_at is not null
order by created_at, question_id;
