with dirty as (
  update wiki.project_link set lease = '', available_at = clock_timestamp()
  where page_id = $1
), cleared as (
  delete from wiki.contribution where page_id = $1
), page as (
  update wiki.page
  set version = version + 1, title = $3, deleted = false,
    confirmed_at = clock_timestamp()
  where id = $1
  returning id, version
)
insert into wiki.version (page_id, number, author, title)
select id, version, $2, $3 from page
returning number;
