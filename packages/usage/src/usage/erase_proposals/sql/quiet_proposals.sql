-- The conversations whose newest proposal is this many days old.
select source
from usage.model_operation
where purpose = 'proposal'
group by source
having max(created_at) < clock_timestamp() - $1::int * interval '1 day'
order by source
limit 200;
