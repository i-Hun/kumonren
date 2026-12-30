-- Readers already holding other locks must not wait for quarantine or restore.
select pg_try_advisory_xact_lock_shared(
  hashtextextended('skill_hub.agent:' || $1::text || '/' || $2::text, 0)
) as acquired;
