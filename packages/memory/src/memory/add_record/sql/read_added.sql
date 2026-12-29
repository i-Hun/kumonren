-- The personal record of this person under this id, if it is theirs.
select text from memory.record where record_id = $1 and person = $2;
