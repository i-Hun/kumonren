delete from people.sign_in_provider where name = $1 returning name;
