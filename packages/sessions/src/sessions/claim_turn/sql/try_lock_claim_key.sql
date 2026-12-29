-- A retry must not skip its own uncommitted lease. Read the key in a fresh
-- statement after acquiring this lock; a hash collision only costs a retry.
select pg_try_advisory_xact_lock(hashtextextended($1::text, 0)) as acquired;
