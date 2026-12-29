-- Every change of a role holds the company, so changes come one after another
-- and nobody uses a right that is being taken away.
select scope
from rights.scope
where scope = 'company' or scope = $1
order by scope
for update;
