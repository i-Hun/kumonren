-- The accounts that a new reservation counts for, and the installation while it
-- has a limit of its own.
insert into usage.share (request_id, account)
select $1::text, account from unnest($2::text[]) as paying (account)
union all
select $1::text, 'installation'
where exists (select 1 from usage.cap where account = 'installation');
