-- The caller holds the turn lock. The time is RFC 3339. A turn that waits
-- gives up its sandbox, so the other conversations of the person go on; the
-- next claim binds it again. The empty name stays: that turn uses none.
update sessions.turn
set waiting_until = $2::text::timestamptz,
  sandbox_name = case when sandbox_name = '' then sandbox_name end
where turn_id = $1;
