-- Owner: packages/usage. Applied migrations are never edited; add a new file.
create schema usage;

-- The money of one account in one period, in microdollars.
--
-- There is no check `reserved_micro + settled_micro <= limit_micro`: the real
-- cost may be above the maximum and is recorded as it is, the debit is never
-- cut. A budget that reached its limit refuses the next reservation instead.
create table usage.budget (
  account text,
  period text,
  limit_micro bigint not null check (limit_micro >= 0),
  reserved_micro bigint not null default 0 check (reserved_micro >= 0),
  settled_micro bigint not null default 0 check (settled_micro >= 0),
  primary key (account, period)
);

-- A turn may use two budgets when a period ends, so this row orders its
-- reservations. The spending of a turn is summed from its reservations, so it
-- needs no counter.
create table usage.turn (
  turn_id text primary key
);

create table usage.reservation (
  request_id text primary key,
  turn_id text not null references usage.turn (turn_id),
  account text not null,
  period text not null,
  route text not null,
  request_digest text not null,
  price_version text not null,
  maximum_micro bigint not null check (maximum_micro > 0),
  state text not null check (state in ('reserved', 'sent', 'settled', 'released')),
  created_at timestamptz not null default clock_timestamp(),
  foreign key (account, period) references usage.budget (account, period)
);

create index reservation_turn on usage.reservation (turn_id);
create index reservation_budget on usage.reservation (account, period);

-- The append-only journal of debits. The primary key makes a second debit of
-- one request impossible.
create table usage.charge (
  request_id text primary key references usage.reservation (request_id),
  model_actual text not null,
  input_tokens bigint not null check (input_tokens > 0),
  output_tokens bigint not null check (output_tokens >= 0),
  cost_micro bigint not null check (cost_micro > 0),
  created_at timestamptz not null default clock_timestamp()
);

create function usage.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'usage.charge is append-only';
end
$$;

create trigger charge_is_append_only
before update or delete or truncate on usage.charge
for each statement execute function usage.refuse_change();
