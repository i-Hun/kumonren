-- Only a settled run has a decision that the sender can audit.
select state = 'sent' as sent
from triggers.run
where trigger_id = $1 and slot = $2 and state in ('sent', 'refused');
