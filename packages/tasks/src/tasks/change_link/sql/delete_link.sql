delete from tasks.link
where parent_id = $1 and child_id = $2;
