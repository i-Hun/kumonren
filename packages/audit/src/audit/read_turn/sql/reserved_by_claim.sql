-- The current claim may have sent a request reserved by its predecessor.
-- Both events belong to the payer's journal. For delegated work only the
-- database clock spans that journal and the sender's claims.
select exists (
  select 1
  from audit.event
  where turn_id = $2
    and (
      kind = 'usage.reserved'
      or (kind = 'usage.sent' and coalesce(facts ->> 'sender_turn', turn_id) = $1)
    )
    and facts ->> 'request_id' = $3::text
    and created_at > coalesce((
      select max(created_at)
      from audit.event
      where turn_id = $1 and kind = 'turn.claimed'
    ), '-infinity')
) as reserved;
