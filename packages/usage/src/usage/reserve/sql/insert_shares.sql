-- The accounts that a new reservation counts for.
insert into usage.share (request_id, account)
select $1, unnest($2::text[]);
