-- Owner: packages/history. Applied migrations are never edited; add a new file.

-- The text of a reply in the parts in which the model wrote it, for a person
-- who watches the turn. This is a temporary copy: the answer of the session is
-- stored elsewhere, and the journal of the turn names a part only by its
-- number. So a part never changes, but unlike history.event it may be deleted:
-- only the live view loses it. Delete the parts of a turn that has ended; while
-- it runs, the next part would take the number of a deleted last one.
create table history.text_part (
  turn_id text not null,
  number bigint not null check (number > 0),
  body text not null check (body <> ''),
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, number)
);

create function history.refuse_text_change() returns trigger language plpgsql as $$
begin
  raise exception 'history.text_part is never changed, only deleted';
end
$$;

create trigger text_part_is_never_changed
before update on history.text_part
for each statement execute function history.refuse_text_change();
