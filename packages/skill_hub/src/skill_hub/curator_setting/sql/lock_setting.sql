-- Serialize changes, including the first write for an owner, against rebuilds.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('skill_hub.curator_setting:' || $1::text, 0)
);