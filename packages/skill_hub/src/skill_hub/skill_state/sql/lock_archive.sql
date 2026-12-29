-- Serializes archive and restore for this skill until the transaction ends.
select true as locked from pg_advisory_xact_lock(
  hashtextextended(jsonb_build_array('skill_hub.archive'::text, $1::text, $2::text)::text, 0)
);
