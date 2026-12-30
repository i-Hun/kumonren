-- Owner: packages/people. Applied migrations are never edited; add a new file.

-- The grant of `emergency on` under which a session of the recovery account
-- began. Without one, or with another one, the session opens nothing there.
alter table people.browser_session add column recovery_grant integer;
