select slot from triggers.manual_run where trigger_id = $1 and request_digest = $2;
