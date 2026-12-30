-- Owner: packages/registry. Applied migrations are never edited; add a new file.

-- A replacement for an untouched distribution draft keeps its original text
-- as a rejected version without sending it to review or moving any label.
create or replace function registry.guard_version() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    if new.state <> 'draft' then
      raise exception 'a version starts as a draft';
    end if;
    return new;
  end if;
  if row(new.scope, new.kind, new.name, new.version)
    is distinct from row(old.scope, old.kind, old.name, old.version) then
    raise exception 'a version keeps its key';
  end if;
  if old.state = 'draft' and new.state = 'draft' then
    return new;
  end if;
  if (old.state, new.state) not in (
    ('draft', 'in_review'), ('in_review', 'published'), ('in_review', 'rejected')
  ) and not (old.kind = 'skill' and old.state = 'draft' and new.state = 'rejected') then
    raise exception 'a version cannot go from % to %', old.state, new.state;
  end if;
  if row(new.body, new.sha256, new.author)
    is distinct from row(old.body, old.sha256, old.author) then
    raise exception 'only a draft changes its text';
  end if;
  return new;
end
$$;
