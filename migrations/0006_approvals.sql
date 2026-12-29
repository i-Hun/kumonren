-- Owner: packages/approvals. Applied migrations are never edited; add a new file.
create schema approvals;

-- One question to people: may this turn run this tool with these arguments?
-- One yes permits one run.
--
-- An expired request has no state of its own: `expires_at` is compared with
-- the clock of the database, so no answer means no without a background job.
create table approvals.request (
  request_id text primary key,
  turn_id text not null,
  tool text not null,
  arguments text not null,
  action_digest text not null,
  approvers text[] not null,
  state text not null default 'open'
    check (state in ('open', 'approved', 'denied', 'used', 'cancelled')),
  decided_by text,
  decided_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  -- A null element would make the check of `decided_by` unknown, and an
  -- unknown check passes.
  constraint request_has_approvers
    check (cardinality(approvers) > 0 and array_position(approvers, null) is null),
  constraint request_decided_by_approver
    check (decided_by is null or decided_by = any (approvers)),
  constraint request_decision_is_whole
    check ((decided_by is null) = (decided_at is null)),
  -- A cancelled request may have been approved before.
  constraint request_state_matches_decision
    check (
      case state
        when 'open' then decided_by is null
        when 'cancelled' then true
        else decided_by is not null
      end
    ),
  constraint request_expires_after_creation check (expires_at > created_at)
);
