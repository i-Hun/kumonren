-- Owner: packages/usage. Applied migrations are never edited; add a new file.

-- What the reservations of one share hold in one period, in microdollars.
--
-- 0021 had no counters: every reservation summed the whole history of its
-- shares while it held the row of the budget. That time grew with the history,
-- and all model requests of an installation waited for each other.
--
-- Triggers keep the total, not the hub: during an upgrade the old hub still
-- writes after this migration, and its requests must count too.
--
-- The hub locks the totals before the budget. The old hub has the other order in
-- its reservation and in its settlement: the budget row first, the totals by a
-- trigger later. So one of these two may deadlock with a transaction of the new
-- hub. PostgreSQL then ends one of them, its caller gets `TryAgain`, and the
-- totals stay exact. A release of the old hub has the order of the new one.
--
-- The new hub tries such a settlement again. The old one does not: the request
-- stays `sent` with its maximum held until the operator settles it with
-- `settle`. Under load that happens many times, so for this release stop the old
-- hub before the new one starts, or expect these held maximums.
--
-- This migration waits for the transactions that are writing requests, and new
-- ones wait until it has summed the history.
--
-- There is no check `used_micro >= 0`: a total that is wrong for any reason
-- must not stop a settlement. The drift report shows a wrong total.
create table usage.share_total (
  account text,
  period text,
  used_micro bigint not null,
  primary key (account, period)
);

-- What one reservation counts for each of its shares: nothing when released,
-- its cost when settled, its maximum in every other case, also when it is
-- settled and no charge explains it.
create function usage.counted_micro(
  state text, maximum_micro bigint, cost_micro bigint
) returns bigint language sql immutable as $$
  select case state
    when 'released' then 0
    when 'settled' then coalesce(cost_micro, maximum_micro)
    else maximum_micro
  end
$$;

-- Every transaction locks the totals of its shares in the order of the bytes of
-- their accounts, so two of them cannot wait for each other. The order must not
-- come from the collation of the database: the hub sorts by bytes.
-- The hub changes the budget after the totals.
create function usage.move_share_totals(
  moved_request text, moved_period text, delta_micro bigint
) returns void language sql as $$
  insert into usage.share_total (account, period, used_micro)
  select s.account, moved_period, delta_micro
  from usage.share s
  where s.request_id = moved_request
  order by convert_to(s.account, 'UTF8')
  on conflict (account, period) do update
  set used_micro = usage.share_total.used_micro + excluded.used_micro
$$;

-- Shares are written in the transaction of their reservation, so nobody else
-- can change its state or its charge here. The hub inserts the shares of a
-- request in the order of their bytes.
create function usage.count_share() returns trigger
language plpgsql as $$
begin
  insert into usage.share_total (account, period, used_micro)
  select
    new.account,
    r.period,
    usage.counted_micro(r.state, r.maximum_micro, c.cost_micro)
  from usage.reservation r
  left join usage.charge c on c.request_id = r.request_id
  where r.request_id = new.request_id
  on conflict (account, period) do update
  set used_micro = usage.share_total.used_micro + excluded.used_micro;
  return null;
end
$$;

-- With count_charge it makes the order of a settlement free: a charge counts
-- once its reservation is settled, whichever of the two is written first.
create function usage.count_state() returns trigger
language plpgsql as $$
declare
  cost bigint;
  delta bigint;
begin
  if 'settled' in (old.state, new.state) then
    cost := (
      select c.cost_micro
      from usage.charge c
      where c.request_id = new.request_id
    );
  end if;
  delta := usage.counted_micro(new.state, new.maximum_micro, cost)
    - usage.counted_micro(old.state, old.maximum_micro, cost);
  if delta <> 0 then
    perform usage.move_share_totals(new.request_id, new.period, delta);
  end if;
  return null;
end
$$;

create function usage.count_charge() returns trigger
language plpgsql as $$
begin
  perform usage.move_share_totals(
    r.request_id, r.period, new.cost_micro - r.maximum_micro
  )
  from usage.reservation r
  where r.request_id = new.request_id
    and r.state = 'settled'
    and r.maximum_micro <> new.cost_micro;
  return null;
end
$$;

-- Sums the history of every share into the empty table, and returns how many
-- totals it wrote.
create function usage.fill_share_totals() returns bigint language sql as $$
  with filled as (
    insert into usage.share_total (account, period, used_micro)
    select
      s.account,
      r.period,
      sum(usage.counted_micro(r.state, r.maximum_micro, c.cost_micro))
    from usage.share s
    join usage.reservation r on r.request_id = s.request_id
    left join usage.charge c on c.request_id = r.request_id
    group by s.account, r.period
    returning account
  )
  select count(*) from filled
$$;

-- No request may be written between the sum below and the triggers. The hub
-- writes these tables in this order too.
lock table usage.reservation, usage.share, usage.charge
in share row exclusive mode;

do $$ begin perform usage.fill_share_totals(); end $$;

create trigger share_is_counted
after insert on usage.share
for each row execute function usage.count_share();

create trigger state_is_counted
after update of state on usage.reservation
for each row when (old.state <> new.state)
execute function usage.count_state();

create trigger charge_is_counted
after insert on usage.charge
for each row execute function usage.count_charge();
