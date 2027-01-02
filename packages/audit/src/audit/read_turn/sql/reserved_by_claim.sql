-- Whether the present claim of the turn reserved this request. The reservation
-- is in the journal of the turn that pays, which for delegated work is another
-- one; only the clock of the database spans both.
select exists (
  select 1
  from audit.event
  where turn_id = $2
    and kind = 'usage.reserved'
    and facts ->> 'request_id' = $3::text
    and created_at > coalesce((
      select max(created_at)
      from audit.event
      where turn_id = $1 and kind = 'turn.claimed'
    ), '-infinity')
) as reserved;
