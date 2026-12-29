-- The kept total of one share, and what its reservations explain: the rule
-- before there were totals, summed over the whole history.
select
  coalesce((
    select t.used_micro
    from usage.share_total t
    where t.account = $1 and t.period = $2
  ), 0)::bigint as kept_micro,
  coalesce((
    select sum(
      case
        when r.state = 'settled' then coalesce(c.cost_micro, r.maximum_micro)
        when r.state in ('reserved', 'sent') then r.maximum_micro
        else 0
      end
    )
    from usage.share s
    join usage.reservation r on r.request_id = s.request_id
    left join usage.charge c on c.request_id = r.request_id
    where s.account = $1 and r.period = $2
  ), 0)::bigint as summed_micro;
