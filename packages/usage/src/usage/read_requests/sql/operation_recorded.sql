-- Whether the hub named the purpose of this request, sent or not.
select exists (
  select 1 from usage.model_operation where request_id = $1
) as recorded;
