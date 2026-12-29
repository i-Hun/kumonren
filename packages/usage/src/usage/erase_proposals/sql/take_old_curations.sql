-- Forgets the oldest requests of the curator of skills that are this many days
-- old. The charges stay. The next period takes the rest.
delete from usage.model_operation
where purpose = 'curator'
  and request_id in (
    select request_id from usage.model_operation
    where purpose = 'curator'
      and created_at < clock_timestamp() - $1::int * interval '1 day'
    order by created_at, request_id
    limit 200
  )
returning request_id;
