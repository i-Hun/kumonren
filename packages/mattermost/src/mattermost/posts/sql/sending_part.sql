-- A message of the result is about to go into a thread. No row while another
-- hub has it.
update mattermost.post set sending_part = $2
where post_id = $1 and surface = $3 and greatest(sent_parts, sending_part) < $2
returning post_id;
