-- Deletes the late events of one turn. The trigger must refuse this.
delete from audit.late_event
where turn_id = $1;
