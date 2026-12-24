//// The PostgreSQL adapters of all slices, as one store.

import pog
import rights/change_role/postgres as change_role
import rights/create_team/postgres as create_team
import rights/domain
import rights/find_owner/postgres as find_owner
import rights/first_administrator/postgres as first_administrator
import rights/list_managed/postgres as list_managed
import rights/list_roles/postgres as list_roles
import rights/open_session/postgres as open_session
import rights/ports
import rights/postgres as shared
import rights/remove_person/postgres as remove_person
import storage

/// Every change of a role is a transaction of its own.
pub fn postgres(db: pog.Connection) -> ports.Store {
  let run = storage.transaction(db, on_failure: shared.store_error, run: _)
  let remove = storage.transaction(db, on_failure: shared.store_error, run: _)
  store(db, run, remove)
}

/// Every change of a role belongs to the open transaction of the caller.
pub fn in_transaction(tx: pog.Connection) -> ports.Store {
  store(tx, fn(write) { write(tx) }, fn(write) { write(tx) })
}

type Run(value) =
  fn(fn(pog.Connection) -> Result(value, ports.StoreError)) ->
    Result(value, ports.StoreError)

/// The two run the same way; a function in a parameter has one type of result.
fn store(
  db: pog.Connection,
  run: Run(domain.Outcome),
  run_removal: Run(Nil),
) -> ports.Store {
  ports.Store(
    held: shared.held(db, _),
    find_scope: list_roles.find_scope(db, _),
    list_teams: fn() { list_managed.teams(db) },
    create_team: fn(team, person) { run(create_team.create(_, team, person)) },
    change_role: fn(new) { run(change_role.change(_, new)) },
    first_administrator: fn(person) {
      run(first_administrator.appoint(_, person))
    },
    remove_person: fn(member, by) {
      run_removal(remove_person.remove(_, member, by))
    },
    list_roles: list_roles.list(db, _),
    open_session: open_session.open(db, _),
    find_session: fn(person, name, team) {
      shared.find_session(db, person, name, team)
    },
    find_owner: find_owner.find(db, _),
    find_team: find_owner.find_team(db, _),
  )
}
