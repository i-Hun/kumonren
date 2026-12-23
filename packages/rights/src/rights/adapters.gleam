//// The PostgreSQL adapters of all slices, as one store.

import pog
import rights/change_role/postgres as change_role
import rights/create_team/postgres as create_team
import rights/find_owner/postgres as find_owner
import rights/first_administrator/postgres as first_administrator
import rights/list_roles/postgres as list_roles
import rights/open_session/postgres as open_session
import rights/ports
import rights/postgres as shared
import storage

/// Every change of a role is a transaction of its own.
pub fn postgres(db: pog.Connection) -> ports.Store {
  let run = storage.transaction(db, on_failure: shared.store_error, run: _)
  ports.Store(
    held: shared.held(db, _),
    find_scope: list_roles.find_scope(db, _),
    create_team: fn(team, person) { run(create_team.create(_, team, person)) },
    change_role: fn(new) { run(change_role.change(_, new)) },
    first_administrator: fn(person) {
      run(first_administrator.appoint(_, person))
    },
    list_roles: list_roles.list(db, _),
    open_session: open_session.open(db, _),
    find_session: fn(person, name) { shared.find_session(db, person, name) },
    find_owner: find_owner.find(db, _),
  )
}
