-- Whether no budget is left: that of the installation, or the limit of one of
-- the shares. What a share used is counted as in share_used of a reservation.
select (
  not exists (
    select 1 from usage.budget b
    where b.account = $1 and b.period = $2
      and b.limit_micro > b.reserved_micro + b.settled_micro
  )
  or exists (
    select 1 from usage.cap c
    where c.account = any($3::text[]) and c.period = $2
      and c.limit_micro <= (
        select coalesce(sum(
          case
            when r.state = 'settled' then coalesce(h.cost_micro, r.maximum_micro)
            when r.state in ('reserved', 'sent') then r.maximum_micro
            else 0
          end
        ), 0)
        from usage.share s
        join usage.reservation r on r.request_id = s.request_id
        left join usage.charge h on h.request_id = r.request_id
        where s.account = c.account and r.period = c.period
      )
  )
) as exhausted;
