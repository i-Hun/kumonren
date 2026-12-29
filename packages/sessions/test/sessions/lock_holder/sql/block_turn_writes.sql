-- Allows the parent lookup (ACCESS SHARE on turn), but not a fresh
-- SELECT FOR UPDATE on turn (ROW SHARE), even for a missing id.
lock table sessions.turn in exclusive mode;
