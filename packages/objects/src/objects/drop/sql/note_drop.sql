-- An object whose record goes away.
insert into objects.stray (name, state)
values ($1, 'dropped');
