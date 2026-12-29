update wiki.project_link set processed = $3, lease = '', available_at = clock_timestamp()
where page_id = $1 and lease = $2;
