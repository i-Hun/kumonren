-- Two decisions about one proposal wait here for each other. For anyone but
-- the owner of the skill there is no row.
select id
from skill_hub.proposal
where id = $1 and scope = any($2)
for update;
