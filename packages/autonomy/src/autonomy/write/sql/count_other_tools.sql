-- How many rules this person has for tools other than this one.
select count(*) as rules
from autonomy.tool_rule
where person = $1 and tool <> $2;
