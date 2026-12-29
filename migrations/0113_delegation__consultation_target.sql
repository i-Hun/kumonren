-- Owner: packages/delegation. The target is the agent's scope/name, not a version.
alter table delegation.consultation
  add column target text not null default '';

-- Older pending calls cannot be matched to a quarantined agent on upgrade.
update delegation.consultation
set deadline = clock_timestamp()
where target = '' and answered_at is null and deadline > clock_timestamp();

create index consultation_pending_by_target on delegation.consultation (target)
  where answered_at is null;
