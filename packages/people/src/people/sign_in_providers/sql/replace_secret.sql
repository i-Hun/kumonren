-- The same secret, sealed again. The settings stay as they are.
update people.sign_in_provider set sealed_secret = $3
where name = $1 and sealed_secret = $2
returning name;
