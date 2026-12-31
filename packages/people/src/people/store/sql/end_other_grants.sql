delete from people.browser_session
where person_id = $1 and coalesce(recovery_grant, 0) <> $2;
