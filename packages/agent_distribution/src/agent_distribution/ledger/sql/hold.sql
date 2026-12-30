-- Even a first install and an erasure must wait for one another.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('agent_distribution.owner:' || $1::text, 0)
);
