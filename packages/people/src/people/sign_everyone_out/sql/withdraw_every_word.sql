-- Nobody but the local user stays confirmed. The local user has no provider
-- that could vouch for them again.
update people.person
set confirmed_at = null
where id <> $1 and confirmed_at is not null;
