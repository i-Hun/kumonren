-- A subject names one person, and the latest sign-in says which.
update directory.entry set subject = null
where subject = $2 and lookup <> $1;
