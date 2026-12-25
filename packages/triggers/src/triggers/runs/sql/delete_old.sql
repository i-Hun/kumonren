delete from triggers.run
where state <> 'due' and ended_at < now() - make_interval(secs => $1::int);
