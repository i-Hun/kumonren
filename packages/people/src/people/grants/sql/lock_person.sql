-- Everybody who writes a grant and a person locks the person first.
select disabled_at is not null as disabled
from people.person
where id = $1
for update;
