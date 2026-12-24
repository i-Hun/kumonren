-- Only the grant that was asked about: not one that the person withdrew or gave
-- anew meanwhile.
delete from people.background_grant where person_id = $1 and sealed = $2;
