-- That somebody withdrew theirs stays.
delete from people.background_grant g
using people.person p
where p.id = g.person_id and p.issuer = $1 and g.sealed is not null;
