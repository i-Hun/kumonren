-- The cookie of an attempt is refused long before that.
delete from people.used_attempt
where used_at < clock_timestamp() - make_interval(secs => $1);
