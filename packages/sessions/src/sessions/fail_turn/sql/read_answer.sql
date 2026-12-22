-- The answer and draft of the turn, read after its lock.
select body as answer, private_draft
from sessions.answer
where turn_id = $1;
