-- The questions for which these turns heard that nobody answered, oldest first.
select turn_id, text, fallback
from questions.question
where turn_id = any($1::text[]) and lapsed_at is not null
order by created_at, question_id;
