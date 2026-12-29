-- Takes an object out of the strays, unless its end has begun.
delete from objects.stray
where name = $1 and state = 'uploaded'
returning name;
