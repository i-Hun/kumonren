-- The verdict of a cycle. The first one stays.
update tasks.cycle
set turn_id = $4, verdict = $5, gaps = $6, evidence_digest = $7,
  exit_code = case when $8 then $9::int end,
  output = case when $8 then $10::text end,
  judge_cost_micro = $11
where task_id = $1 and claim_no = $2 and cycle_no = $3 and verdict is null;
