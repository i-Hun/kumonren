-- The next request of each open browser asks the provider: none may live on a
-- word from before the question that was refused.
update people.browser_session s
set confirmed_at = least(
  s.confirmed_at,
  clock_timestamp() - make_interval(secs => $2)
)
from people.background_grant g
where s.person_id = $1
  and g.person_id = s.person_id
  and s.confirmed_at < g.asking_since;
