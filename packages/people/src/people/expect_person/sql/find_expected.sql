-- The people of these subjects who are here already. Nobody is locked.
select
  id,
  subject,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted
from people.person
where issuer = $1 and subject = any($2::text[]);
