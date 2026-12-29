-- Every skill that is shared now, and with whom.
select scope, name, with_scope
from skill_hub.shared
order by scope, name, with_scope;
