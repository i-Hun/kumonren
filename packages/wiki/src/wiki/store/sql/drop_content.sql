-- Withdrawals still apply if a person makes the page again.
with unlinked as (
  delete from wiki.project_link where page_id = $1
), versions as (
  delete from wiki.version where page_id = $1
)
update wiki.page set deleted = true, title = '' where id = $1;
