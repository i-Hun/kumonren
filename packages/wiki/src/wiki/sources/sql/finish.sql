-- Consume the lease exactly once, including on unchanged or failed passes.
update wiki.source set lease = lease + 1, failed = $3,
  position_token = case when $3 then position_token else $4 end,
  last_success = case when $3 then last_success else clock_timestamp() end,
  available_at = clock_timestamp() + make_interval(mins => minutes)
where id = $1 and lease = $2 and available_at > clock_timestamp();
