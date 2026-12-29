-- An object that is on its way into the bucket.
insert into objects.stray (name, state)
values ($1, 'uploaded');
