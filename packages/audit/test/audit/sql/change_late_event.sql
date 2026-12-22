-- Changes an event of the late series. The trigger must refuse this.
update audit.late_event
set kind = 'changed'
where turn_id = $1;
