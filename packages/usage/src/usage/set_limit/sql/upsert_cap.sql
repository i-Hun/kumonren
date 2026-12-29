-- A limit may go below what is used; the next reservation is then refused.
insert into usage.cap (account, period, limit_micro)
values ($1, $2, $3)
on conflict (account, period) do update set limit_micro = excluded.limit_micro;
