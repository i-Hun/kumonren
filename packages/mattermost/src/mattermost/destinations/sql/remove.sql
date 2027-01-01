delete from mattermost.destination where id = $1 returning id;
