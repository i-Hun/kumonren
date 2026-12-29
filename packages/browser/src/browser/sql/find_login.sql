select person_id, origin, username, sealed from browser.login where person_id = $1 and origin = $2
