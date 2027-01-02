-- Read when a turn of an automated message opens. The caller holds the session.
-- The work of a lead that a person started counts for nobody.
update sessions.session part
set person = coalesce(lead.automated_for, ''), claim_order = lead.claim_order
from sessions.turn lead
where part.session_id = $1 and lead.turn_id = $2 and part.claim_order is null;
