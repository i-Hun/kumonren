-- Owner: packages/memory. Applied migrations are never edited; add a new file.

alter table memory.record
  add column agent text,
  add constraint named_agent_is_personal check (
    agent is null or (person is not null
      and char_length(agent) <= 64 and agent ~ '^[a-z0-9]+(-[a-z0-9]+)*$')
  ),
  add column scope text not null generated always as (
    case
      when team is not null then team
      when agent is null then 'person/' || person
      else 'agent/' || person || '/' || agent
    end
  ) stored;

create index record_in_scope on memory.record (scope);

-- Only legacy scopes have entries in semantic engines. Queue their changes
-- in the same transaction as the record, including deletions and erasure.
create function memory.queue_index_change() returns trigger language plpgsql as $$
begin
  insert into memory.index_change (record_id)
  values (coalesce(new.record_id, old.record_id))
  on conflict (record_id) do update set version = default, refused = false;
  return null;
end;
$$;

create trigger changed_indexed_record
  after insert or update of text on memory.record
  for each row when (new.agent is null)
  execute function memory.queue_index_change();

create trigger deleted_indexed_record
  after delete on memory.record
  for each row when (old.agent is null)
  execute function memory.queue_index_change();
