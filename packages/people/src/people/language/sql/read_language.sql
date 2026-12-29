-- A browser preference is not a choice made by the person.
select language from people.person where id = $1 and language is not null;
