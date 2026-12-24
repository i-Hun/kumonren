update questions.question
set answer = $2, answered_at = clock_timestamp()
where question_id = $1 and answer is null;
