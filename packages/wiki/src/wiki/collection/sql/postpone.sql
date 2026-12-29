update wiki.evidence
set available_at = clock_timestamp() + make_interval(mins => $3)
where id = $1 and lease = $2;
