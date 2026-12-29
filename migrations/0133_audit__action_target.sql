-- Owner: packages/audit. The history of one card is read by its target.
create index action_by_target on audit.action (target, id);
