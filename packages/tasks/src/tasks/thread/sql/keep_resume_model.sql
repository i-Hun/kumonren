-- A Done continuation keeps the exact price route saved on the prior claim.
update tasks.claim next set model = prior.model, model_source = prior.model_source
from tasks.claim prior
where next.task_id = $1 and next.claim_no = $3 and next.outcome is null
  and prior.task_id = next.task_id and prior.claim_no = $2
  and prior.outcome = 'finished' and prior.model is not null;
