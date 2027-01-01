-- Owner: packages/delegation. Splits stay for good, and the parts of a
-- conversation are found level by level from the conversation that leads them.
create index split_by_lead_session on delegation.split (lead_session_id);
