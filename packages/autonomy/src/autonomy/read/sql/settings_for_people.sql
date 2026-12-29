-- One snapshot of the personal settings needed by the operator.
select person, 'mode' as kind, '' as name, mode as value
from autonomy.person where person = any($1::text[]) and mode is not null
union all
select person, 'aspect', aspect, value
from autonomy.difference where person = any($1::text[])
union all
select person, 'tool', tool, value
from autonomy.tool_rule where person = any($1::text[]);
