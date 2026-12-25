-- The cycles of a card, oldest first.
select claim_no, cycle_no, session_id,
  coalesce(message_sequence, 0) as message_sequence,
  coalesce(turn_id, '') as turn_id,
  coalesce(verdict, '') as verdict,
  coalesce(gaps, '') as gaps,
  coalesce(evidence_digest, '') as evidence_digest,
  exit_code is not null as checked,
  coalesce(exit_code, 0) as exit_code,
  coalesce(output, '') as output,
  judge_cost_micro
from tasks.cycle
where task_id = $1
order by claim_no, cycle_no;
