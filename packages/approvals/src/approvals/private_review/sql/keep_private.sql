with marked as (
  update approvals.request
  set private_review = true
  where request_id = $1 and action_digest = $2
    and approvers = array[$3::text] and not private_review
    and state = 'open' and expires_at > clock_timestamp()
  returning request_id, action_digest
)
insert into approvals.private_pending (request_id, action_digest, owner_id, sealed, proof_verifier)
select request_id, action_digest, $3, $4::bytea, $5::bytea from marked;
