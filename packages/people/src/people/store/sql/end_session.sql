delete from people.browser_session where id = $1 returning person_id;
