with versions as (
  delete from wiki.version where page_id = $1
), withdrawn as (
  delete from wiki.withdrawn where page_id = $1
)
update wiki.page set deleted = true, title = '' where id = $1;
