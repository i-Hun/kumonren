-- The whole row as text, to look for a secret in it.
select s::text as content from people.browser_session s where id = $1;
