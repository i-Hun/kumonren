-- Owner: packages/models. Whether the turn sleeps because a limit on spending
-- is reached. A change of a limit ends such a sleep, and no other.
alter table models.park add column for_money boolean not null default false;
