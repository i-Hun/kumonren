-- A change that a scope proposes to a skill of another. Many may wait at once,
-- so a proposal is no version; when the owner takes one, its text becomes the
-- draft with the number `version`. `base` is the version it was made from.
create table skill_hub.proposal (
  id text primary key,
  scope text not null,
  name text not null,
  from_scope text not null check (from_scope <> scope),
  base integer not null check (base > 0),
  body text not null,
  sha256 text not null,
  note text not null,
  proposed_by text not null,
  proposed_at timestamptz not null default clock_timestamp(),
  version integer check (version > 0),
  answer text,
  decided_by text,
  decided_at timestamptz,
  constraint proposal_digest_matches_body
    check (sha256 = encode(sha256(convert_to(body, 'UTF8')), 'hex')),
  -- Open: nothing of the decision. Decided: a person, a time, and either the
  -- version it became or the answer why not.
  constraint proposal_has_one_decision check (
    num_nonnulls(version, answer) = num_nonnulls(decided_by)
    and num_nonnulls(decided_by) = num_nonnulls(decided_at)
  )
);

create index proposal_by_skill on skill_hub.proposal (scope, name);
create index proposal_by_sender on skill_hub.proposal (from_scope);

create function skill_hub.guard_proposal() returns trigger language plpgsql as $$
begin
  if old.decided_by is not null then
    raise exception 'a decision is final';
  end if;
  if row(new.id, new.scope, new.name, new.from_scope, new.base, new.body,
         new.sha256, new.note, new.proposed_by, new.proposed_at)
    is distinct from
    row(old.id, old.scope, old.name, old.from_scope, old.base, old.body,
        old.sha256, old.note, old.proposed_by, old.proposed_at) then
    raise exception 'a proposal keeps its text';
  end if;
  return new;
end
$$;

create trigger proposal_is_guarded
before update on skill_hub.proposal
for each row execute function skill_hub.guard_proposal();

create trigger proposal_is_never_removed
before delete or truncate on skill_hub.proposal
for each statement execute function skill_hub.refuse_change();
