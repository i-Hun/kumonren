-- The accounts that a new reservation counts for, and the installation while it
-- has a limit of its own. The trigger locks the totals in the order of the
-- rows, so it is that of usage.move_share_totals: the bytes of the accounts.
insert into usage.share (request_id, account)
select $1::text, account
from (
  select account from unnest($2::text[]) as paying (account)
  union all
  select 'installation'
  where exists (select 1 from usage.cap where account = 'installation')
) as counted
order by convert_to(account, 'UTF8');
