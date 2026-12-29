-- Takes back every share that is not among the kept ones.
insert into skill_hub.access (scope, name, with_scope, change, given, changed_by)
select a.scope, a.name, a.with_scope, a.change + 1, false, $4::text
from skill_hub.access a
where a.given
  and not exists (
    select 1
    from skill_hub.access later
    where later.scope = a.scope and later.name = a.name
      and later.with_scope = a.with_scope and later.change > a.change
  )
  and not exists (
    select 1
    from unnest($1::text[], $2::text[], $3::text[]) as k(scope, name, with_scope)
    where k.scope = a.scope and k.name = a.name and k.with_scope = a.with_scope
  );
