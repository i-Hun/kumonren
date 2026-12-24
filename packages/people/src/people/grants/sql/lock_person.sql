-- Everybody who writes a grant and a person locks the person first.
select disabled_at is not null or admitted_at is null as closed
from people.person
where id = $1
for update;
