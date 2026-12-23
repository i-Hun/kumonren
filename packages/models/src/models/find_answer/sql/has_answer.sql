-- A paid answer may predate the journal entry of a killed engine.
select request_id from models.answer where request_id = $1;
