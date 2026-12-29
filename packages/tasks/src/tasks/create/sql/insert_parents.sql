insert into tasks.link (parent_id, child_id, board_id)
select parent.id, $1, $2
from unnest($3::text[]) as parent (id);
