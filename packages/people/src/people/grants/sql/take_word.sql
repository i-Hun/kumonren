-- Not a word that the provider gave after it was asked with the grant.
update people.person p
set confirmed_at = null
from people.background_grant g
where p.id = $1
  and g.person_id = p.id
  and p.confirmed_at < g.asking_since;
