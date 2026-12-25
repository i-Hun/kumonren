-- The next start, or none with a time of 0.
update triggers.trigger
set next_at = to_timestamp(nullif($2::bigint, 0)), next_wall = nullif($3::bigint, 0)
where id = $1;
