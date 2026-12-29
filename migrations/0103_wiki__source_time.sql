-- Owner: packages/wiki. Applied migrations are never edited; add a new file.

-- Keep the source clock independent of both the lease and the displayed link.
-- Old messages only have a date; do not mistake their last lease for receipt.
alter table wiki.evidence add column source_at timestamptz;
update wiki.evidence
set source_at = memory_revision::timestamp at time zone 'UTC'
where memory_revision <> '';
create index evidence_source on wiki.evidence (scope, source);
