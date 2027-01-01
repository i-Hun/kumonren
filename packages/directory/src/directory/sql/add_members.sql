insert into directory.membership (group_id, entry_id)
select $1, member from unnest($2::text[]) as member;
