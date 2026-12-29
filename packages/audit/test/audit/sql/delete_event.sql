-- Deletes the events of one turn. The trigger must refuse this.
delete from audit.event
where turn_id = $1;
