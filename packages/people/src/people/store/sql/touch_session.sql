update people.browser_session set seen_at = clock_timestamp() where id = $1;
