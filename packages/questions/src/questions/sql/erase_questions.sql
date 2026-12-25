-- The questions of these turns and their answers.
delete from questions.question where turn_id = any($1::text[]);
