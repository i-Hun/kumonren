-- Stores the next part of the text of a turn that the caller has locked.
insert into history.text_part (turn_id, number, body)
select $1, coalesce(max(number), 0) + 1, $2
from history.text_part
where turn_id = $1
returning number;
