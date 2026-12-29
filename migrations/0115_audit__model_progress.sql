-- Owner: packages/audit. Text requests are named turn/key, with optional
-- retry suffixes. Image requests and other unscoped keys are not model steps.
create index event_model_progress on audit.event
  (split_part(facts ->> 'request_id', '/', 1), created_at desc)
where kind in ('usage.sent', 'reply.text', 'usage.settled')
  and split_part(facts ->> 'request_id', '/', 2) <> '';
