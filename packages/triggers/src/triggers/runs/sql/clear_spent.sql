-- Under the locks, a fresh snapshot also sees a run added before them.
with cleared as (
  update triggers.trigger t
  set removed_at = coalesce(t.removed_at, now()), prompt = '', script = null
  where t.id = any($1::text[])
    and not exists (select 1 from triggers.run r where r.trigger_id = t.id)
  returning t.id
), forgotten as (
  update triggers.conversation_loop l set stop_condition = null
  from cleared c where l.trigger_id = c.id
)
select count(*) as count from cleared;
