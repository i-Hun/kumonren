delete from directory.membership
where group_id = $1 and entry_id = any($2::text[]);
