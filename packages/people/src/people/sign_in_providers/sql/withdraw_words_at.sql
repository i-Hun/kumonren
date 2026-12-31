update people.person set confirmed_at = null
where issuer = $1 and confirmed_at is not null;
