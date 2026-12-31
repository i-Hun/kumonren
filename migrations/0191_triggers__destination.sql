-- Where the runs of a team schedule are posted. No reference to the list of
-- destinations: a removed one must be noticed, not cleared.
alter table triggers.trigger add column destination text;
