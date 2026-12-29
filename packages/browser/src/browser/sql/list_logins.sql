select origin, username from browser.login where person_id = $1 order by origin
