delete from people.browser_session s
using people.person p
where p.id = s.person_id and p.issuer = $1;
