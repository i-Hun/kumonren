-- A turn claimed before turns had sandbox names, as an upgrade leaves it.
update sessions.turn set sandbox_name = null
where turn_id = $1 and claim_key is not null;
