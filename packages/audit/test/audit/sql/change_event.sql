-- Changes an event of one turn. The trigger must refuse this.
update audit.event
set kind = 'changed'
where turn_id = $1;
