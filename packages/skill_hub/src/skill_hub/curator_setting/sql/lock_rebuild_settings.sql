-- Hold both effective settings stable while a rewrite is written.
select true as locked from
  pg_advisory_xact_lock_shared(hashtextextended('skill_hub.curator_setting:installation', 0)) as installation,
  pg_advisory_xact_lock_shared(hashtextextended('skill_hub.curator_setting:' || $1::text, 0)) as owner;