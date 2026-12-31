-- The destination stays for its team; only who added it is forgotten.
update mattermost.destination set added_by = '' where added_by = $1;
