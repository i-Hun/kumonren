-- Unlike ordinary named schedules, a loop is bound to the erased session.
with scrubbed as (
  update triggers.trigger t
  set removed_at = coalesce(t.removed_at, now()), next_at = null, next_wall = null,
    name = '', prompt = '', conversation = null
  from triggers.conversation_loop l
  where t.id = l.trigger_id and l.session_id = any($1::text[])
  returning t.id
), forgotten as (
  delete from triggers.conversation_loop l using scrubbed t
  where l.trigger_id = t.id returning l.trigger_id
)
delete from triggers.run r using forgotten l where r.trigger_id = l.trigger_id;
