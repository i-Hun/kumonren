-- The original held call binds its split and, by cascade, its parts.
update delegation.split
set call_id = $2
where lead_turn_id = $1 and call_id = '' and digest = $3
  and not background and closed_at is null;
