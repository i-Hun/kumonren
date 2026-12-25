-- Notices are tried for a day, and a program can read them until they are `$1`
-- seconds old.
delete from webhooks.notice
where created_at < now() - make_interval(secs => $1);
