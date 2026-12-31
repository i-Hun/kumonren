-- 0 where the session began under no grant.
select coalesce(recovery_grant, 0)::integer as recovery_grant
from people.browser_session
where id = $1;
