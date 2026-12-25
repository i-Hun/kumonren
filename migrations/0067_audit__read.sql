-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- A number of the action log is given before its transaction commits, so a
-- reader could pass a number that only shows up later. Every insert holds this
-- lock shared until its transaction ends. A reader takes it alone for a moment:
-- then every number up to the newest one is final.
create function audit.order_actions() returns trigger language plpgsql as $$
begin
  perform pg_advisory_xact_lock_shared(hashtextextended('audit.action', 0));
  return null;
end
$$;

create trigger action_is_ordered
before insert on audit.action
for each statement execute function audit.order_actions();

-- How far the action log went to its destination. `next_at` is a lease: another
-- hub, or the same one after a failure, goes on then.
create table audit.forwarding (
  only_row boolean primary key default true check (only_row),
  sent bigint not null default 0,
  next_at timestamptz not null default '-infinity'
);

insert into audit.forwarding default values;

-- The filters of a reader: by person, and the turns of the sessions of a team.
create index action_by_actor on audit.action (actor, id);
create index action_by_person_served on audit.action (on_behalf_of, id);
create index event_turn_session on audit.event ((facts ->> 'session_id'))
where kind = 'turn.opened';
