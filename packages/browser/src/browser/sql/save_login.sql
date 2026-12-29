insert into browser.login (person_id, origin, username, sealed)
select $1::text, $2::text, $3::text, $4::bytea
where (select count(*) from browser.login
       where person_id = $1 and origin <> $2) < $5::bigint
on conflict (person_id, origin)
do update set username = excluded.username, sealed = excluded.sealed
