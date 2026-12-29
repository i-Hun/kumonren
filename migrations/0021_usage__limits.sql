-- Owner: packages/usage.
-- A share says that a request counts for an account: the person who pays and
-- each of their teams, as `person/<person id>` and `team/<name>`.
create table usage.share (
  request_id text references usage.reservation (request_id),
  account text,
  primary key (request_id, account)
);

create index share_account on usage.share (account);

-- The limit of an account in one period, in microdollars. There are no
-- counters: what is used is summed from the reservations that have the share.
create table usage.cap (
  account text,
  period text,
  limit_micro bigint not null check (limit_micro >= 0),
  primary key (account, period)
);
