-- Changes an answer. The trigger must refuse this.
update models.answer
set output = output || 'x'
where request_id = $1;
