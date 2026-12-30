-- The archive/restore lock, held for a publication decision without waiting.
select pg_try_advisory_xact_lock_shared(
  hashtextextended(jsonb_build_array('skill_hub.archive'::text, $1::text, $2::text)::text, 0)
) as acquired;
