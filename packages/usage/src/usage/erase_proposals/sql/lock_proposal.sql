-- Holds the record of a proposal while its answer is saved, so an erasure waits.
select 1 as found
from usage.model_operation
where purpose in ('proposal', 'curator') and request_id = $1
for share;
