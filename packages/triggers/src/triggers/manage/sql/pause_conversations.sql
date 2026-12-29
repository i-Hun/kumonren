-- A name alone is not an address: it is local to both the owner and team.
update triggers.trigger t set paused = true
from unnest($1::text[], $2::text[], $3::text[]) as chosen(person, scope, name)
where t.person_id = chosen.person and t.conversation = chosen.name
  and coalesce('team/' || t.team, '') = chosen.scope and t.removed_at is null
returning t.id;
