-- The hub checked the answers of these exact openings. Match the evidence
-- under the card lock before freeing children or recording acceptance.
select exists (
  select 1 from tasks.task t join tasks.claim c using (task_id)
  where t.task_id = $1 and t.claim_no = $2 and c.claim_no = t.claim_no
    and t.body = $3 and c.result = $4
    and c.verification_turn is not distinct from nullif($5::text, '')
    and c.review_turn is not distinct from nullif($6::text, '')
    and (c.verification_turn is not null) = (t.review_class in ('result', 'change'))
    and (c.review_turn is not null) = (t.review_class in ('legacy', 'change'))
) as verified;
