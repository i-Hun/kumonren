-- Forgets the proposals of a person or of these conversations, and says which
-- requests they were. The charges stay.
delete from usage.model_operation
where purpose in ('proposal', 'curator') and (scope = $1 or source = any($2::text[]))
returning request_id;
