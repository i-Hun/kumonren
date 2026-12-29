-- The caller holds the turn lock. The time is RFC 3339. A turn that waits
-- gives up its sandbox, so the other conversations of the person go on; the
-- next claim binds it again. The empty name stays: that turn uses none. A
-- sandbox of this turn alone stays too, with its files.
update sessions.turn
set waiting_until = $2::text::timestamptz,
  warned_at = null, protected_until = null, local_until = null, progress_step = 'continuing',
  sandbox_name = case
    when sandbox_name = '' or sandbox_name = sessions.turn_sandbox(turn_id)
    then sandbox_name
  end
where turn_id = $1;
