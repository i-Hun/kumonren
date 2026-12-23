-- The person of a session. They stay locked, so of two sessions that end at the
-- same moment one is seen as the last.
select p.id
from people.person p
join people.browser_session s on s.person_id = p.id
where s.id = $1
for update of p;
