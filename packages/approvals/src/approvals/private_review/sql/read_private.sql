select payload.sealed
from approvals.private_pending as payload
join approvals.request as request on request.request_id = payload.request_id
where payload.request_id = $1 and payload.action_digest = $2 and payload.owner_id = $3
  and request.state = $4 and request.expires_at > clock_timestamp();
