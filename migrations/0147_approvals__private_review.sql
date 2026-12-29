-- Owner: packages/approvals. Applied migrations are never edited; add a new file.
alter table approvals.request add column private_review boolean not null default false;

create table approvals.private_pending (
  request_id text primary key references approvals.request (request_id) on delete cascade,
  action_digest text not null,
  owner_id text not null,
  sealed bytea not null,
  proof_verifier bytea not null check (octet_length(proof_verifier) = 32)
);

create function approvals.protect_private_pending() returns trigger
language plpgsql as $$
begin
  if tg_op = 'UPDATE' then
    raise exception 'private review payloads are immutable';
  end if;
  if not exists (
    select 1 from approvals.request
    where request_id = new.request_id and action_digest = new.action_digest
      and approvers = array[new.owner_id] and private_review and state = 'open'
  ) then
    raise exception 'private review does not match its request';
  end if;
  return new;
end;
$$;

create trigger private_pending_is_bound_and_immutable
before insert or update on approvals.private_pending
for each row execute function approvals.protect_private_pending();

create function approvals.scrub_private_pending() returns trigger
language plpgsql as $$
begin
  if old.private_review and (
    not new.private_review or row(new.request_id, new.action_digest, new.approvers)
      is distinct from row(old.request_id, old.action_digest, old.approvers)
  ) then
    raise exception 'private review request binding is immutable';
  end if;
  if new.private_review and new.state in ('used', 'denied', 'cancelled') then
    delete from approvals.private_pending where request_id = new.request_id;
  end if;
  return new;
end;
$$;

create trigger request_scrubs_private_pending
after update on approvals.request
for each row when (old.private_review or new.private_review)
execute function approvals.scrub_private_pending();
