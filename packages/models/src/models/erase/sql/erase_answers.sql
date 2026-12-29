-- The saved answers of these requests. What they cost stays in `usage`.
delete from models.answer where request_id = any($1::text[]);
