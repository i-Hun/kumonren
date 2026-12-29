-- The caller holds both locks. Signal the end of an incident only once.
with previous as materialized (
  select turn_id, warned_at is not null as warned,
         coalesce(nullif($5::text, '')::timestamptz, clock_timestamp()) as made_at
  from sessions.turn where turn_id = $1
    -- The journal and a session summary cannot own the same request key.
    and not exists (
      select 1 from sessions.summary
      where writer_id = $1 and request_key = nullif($4::text, '')
    )
)
update sessions.turn t
set progress_at = p.made_at, progress_step = $2, warned_at = null,
    -- Only a journal write changes the set of outstanding local calls.
    local_until = case when $4::text = '' then t.local_until
                       else to_timestamp(nullif($7::bigint, 0) / 1000000.0) end,
    local_unknown = t.local_unknown or $8::boolean,
    protected_until = case
      when $6::bigint > 0 then to_timestamp($6::bigint / 1000000.0)
      when $3::int > 0 then p.made_at + make_interval(secs => $3::int)
    end
from previous p where t.turn_id = p.turn_id
returning p.warned;
