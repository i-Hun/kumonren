-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- An older hub omits both queue columns. Leave claim_order null until the
-- BEFORE trigger so current hubs (including typed messages) skip the lookup.
-- The NOT NULL constraint still checks the result.
alter table sessions.turn alter column claim_order drop default;

create function sessions.order_legacy_turn() returns trigger language plpgsql as $$
declare
  origin sessions.session;
begin
  new.claim_order := new.created_at;
  if new.state = 'running' then
    origin := (
      select s from sessions.session s
      join sessions.message m on m.session_id = s.session_id
      where s.session_id = new.session_id and m.sequence = new.message_sequence and m.automated
    );
    if origin.session_id is not null then
      new.automated_for := coalesce(origin.person, '');
      new.claim_order := coalesce(origin.claim_order, new.created_at + interval '1 day');
    end if;
  end if;
  return new;
end;
$$;

create trigger order_legacy_turn before insert on sessions.turn
for each row when (new.claim_order is null) execute function sessions.order_legacy_turn();

-- Older hubs could still open turns between 0213 and this migration. Keep the
-- time they have already waited, and never change a current hub's attribution.
update sessions.turn t
set automated_for = coalesce(s.person, ''),
    claim_order = coalesce(s.claim_order, t.created_at + interval '1 day')
from sessions.session s
join sessions.message m on m.session_id = s.session_id
where t.state = 'running' and t.automated_for is null
  and t.session_id = s.session_id and t.message_sequence = m.sequence and m.automated;
