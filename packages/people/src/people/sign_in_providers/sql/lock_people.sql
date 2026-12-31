-- The person comes first, as everywhere: two orders of locks could meet.
select id from people.person where issuer = $1 order by id for update;
