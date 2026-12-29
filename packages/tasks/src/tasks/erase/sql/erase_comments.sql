with comments as (
  delete from tasks.comment where author = $1 and kind in ('person', 'answer')
)
delete from tasks.thread_delivery where author = $1
returning session_id, sequence;
