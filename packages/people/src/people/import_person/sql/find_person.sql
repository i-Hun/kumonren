select id, disabled_at is not null as disabled
from people.person
where issuer = $1 and subject = $2;
