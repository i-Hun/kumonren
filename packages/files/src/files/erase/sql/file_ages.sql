-- Every conversation with files, and whether the newest is this many days old.
select
  session_id,
  max(created_at) < clock_timestamp() - $1::int * interval '1 day' as quiet
from files.file
group by session_id
order by session_id;
