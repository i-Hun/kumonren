-- A person who is let in again gives a new one at sign-in. That they withdrew it
-- stays.
delete from people.background_grant
where person_id = $1 and sealed is not null;
