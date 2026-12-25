-- The object is gone.
delete from objects.stray
where name = $1 and state = 'doomed';
