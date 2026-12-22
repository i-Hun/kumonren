-- Deletes an answer. The trigger must refuse this.
delete from models.answer
where request_id = $1;
