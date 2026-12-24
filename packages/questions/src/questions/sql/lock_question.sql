-- The row lock orders an answer and the end of the wait. Nothing else is read
-- here: this statement may read the clock before it waits for the lock.
select question_id
from questions.question
where question_id = $1
for update;
