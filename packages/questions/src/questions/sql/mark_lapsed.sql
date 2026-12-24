-- Changes a row only the first time.
update questions.question
set lapsed_at = clock_timestamp()
where question_id = $1 and lapsed_at is null;
