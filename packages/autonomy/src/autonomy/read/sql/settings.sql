-- Everything of one person in one look: the mode, the differences, the tools.
select 'mode' as kind, '' as name, mode as value
from autonomy.person
where person = $1 and mode is not null
union all
select 'aspect', aspect, value
from autonomy.difference
where person = $1
union all
select 'tool', tool, value
from autonomy.tool_rule
where person = $1;
