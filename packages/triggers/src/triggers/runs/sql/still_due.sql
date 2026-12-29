-- A sender may have fetched this run before quarantine and release.
select slot from triggers.run where trigger_id = $1 and slot = $2 and state = 'due';
