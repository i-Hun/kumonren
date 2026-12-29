-- Already holding the session: never wait for a writer that may need it.
select scope, name, pg_try_advisory_xact_lock_shared(
  hashtextextended('skill_hub.agent:' || scope || '/' || name, 0)
) as acquired
from skill_hub.chosen_agent where conversation = $1;
