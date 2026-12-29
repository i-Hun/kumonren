-- The ids come in one text with a space between two.
insert into directory.membership (group_id, entry_id)
select $1, member from unnest(string_to_array($2, ' ')) as member
on conflict do nothing;
