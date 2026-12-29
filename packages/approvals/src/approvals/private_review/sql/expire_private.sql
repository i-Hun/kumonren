with expired as (
  select payload.request_id
  from approvals.private_pending as payload
  join approvals.request as request on request.request_id = payload.request_id
  where request.expires_at <= statement_timestamp()
  order by request.expires_at, payload.request_id
  limit 100
  for update of payload skip locked
)
delete from approvals.private_pending as payload using expired
where payload.request_id = expired.request_id;
