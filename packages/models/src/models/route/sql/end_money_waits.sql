-- A limit has changed: the turns that sleep without money look again now.
update models.park set until_at = clock_timestamp(), resumes = 0
where for_money and until_at > clock_timestamp()
returning turn_id;
