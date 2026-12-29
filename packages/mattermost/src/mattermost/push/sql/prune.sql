with expired as (
  delete from mattermost.pushed_mention
  where written_ms < (extract(epoch from statement_timestamp()) * 1000)::bigint - 86400000
)
delete from mattermost.telegram_recent
where written_ms < (extract(epoch from statement_timestamp()) * 1000)::bigint - 604800000;
