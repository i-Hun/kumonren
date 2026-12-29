select proof_verifier from approvals.private_pending
where request_id = $1 and action_digest = $2 and owner_id = $3;
