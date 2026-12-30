//// Fake stores for handler tests. Every function that a test does not replace
//// fails with a defect, so an unexpected call is visible in the result.

import gleam/list
import rights
import rights/domain
import rights/ports

pub fn unreachable() -> ports.Store {
  let unused = ports.StoreDefect(detail: "the store must not be called")
  ports.Store(
    held: fn(_) { Error(unused) },
    find_scope: fn(_) { Error(unused) },
    create_team: fn(_, _) { Error(unused) },
    change_role: fn(_) { Error(unused) },
    first_administrator: fn(_, _) { Error(unused) },
    remove_person: fn(_, _) { Error(unused) },
    shut_out: fn(_, _) { Error(unused) },
    list_roles: fn(_) { Error(unused) },
    list_teams: fn() { Error(unused) },
    open_session: fn(_) { Error(unused) },
    find_session: fn(_, _, _) { Error(unused) },
    find_owner: fn(_) { Error(unused) },
    find_right: fn(_, _) { Error(unused) },
  )
}

/// `ann` leads `finance`, `bob` is its member, `eve` is an administrator and
/// everyone else has no role.
pub fn people() -> ports.Store {
  ports.Store(
    ..unreachable(),
    held: fn(person) {
      case person {
        "ann" -> Ok([domain.Held(domain.Team("finance"), domain.Lead)])
        "bob" -> Ok([domain.Held(domain.Team("finance"), domain.Member)])
        "eve" -> Ok([domain.Held(domain.Company, domain.Lead)])
        _ -> Ok([])
      }
    },
    find_scope: fn(scope) {
      let known = [domain.Company, domain.Team("finance")]
      Ok(case list.contains(known, scope) {
        True -> domain.Exists
        False -> domain.Missing
      })
    },
  )
}

/// Every error of a store with what the caller must get for it.
pub fn errors() -> List(#(ports.StoreError, rights.Refusal)) {
  [
    #(ports.StoreUnavailable, rights.TryAgain),
    #(ports.StoreDefect(detail: "x"), rights.Failed(detail: "x")),
    #(ports.Refused(domain.RoleChanged), rights.RoleChanged),
    #(ports.Refused(domain.LastAdministrator), rights.LastAdministrator),
  ]
}
