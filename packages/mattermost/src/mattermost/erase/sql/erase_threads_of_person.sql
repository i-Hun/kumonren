-- The threads of the conversations of this person.
delete from mattermost.thread where person_id = $1;
