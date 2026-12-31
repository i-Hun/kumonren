-- Separate statement: after waiting, read the decision in a fresh snapshot.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('skill_hub.agent:' || $1::text || '/' || $2::text, 0)
);
