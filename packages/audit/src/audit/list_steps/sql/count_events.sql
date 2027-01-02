-- How many events of these kinds each of these turns has.
select turn_id, count(*) as events
from audit.event
where turn_id = any($1::text[]) and kind = any($2::text[])
group by turn_id;
