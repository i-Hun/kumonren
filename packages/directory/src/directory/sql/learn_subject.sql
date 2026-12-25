-- Also one that was removed before anybody signed in. No row when it was known
-- already, or the directory does not know the person.
update directory.entry set subject = $2
where lookup = $1 and subject is distinct from $2
returning id;
