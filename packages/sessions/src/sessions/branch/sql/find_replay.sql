select sequence, assistant, name from sessions.branch_request
where source_id = $1 and request_key = $2;
