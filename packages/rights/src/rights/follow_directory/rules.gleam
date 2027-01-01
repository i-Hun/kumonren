//// What the groups of a company directory change in the roles of a person. Pure.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import rights/domain.{
  type Held, type Role, type Scope, Auditor, Company, Held, Lead, Member,
  Operator,
}

/// What a company directory wants of the role of one person in one scope now.
pub type Now {
  Now(scope: Scope, role: Option(Role), changed_by: String, number: Int)
}

/// What a company directory says about the roles of a person.
pub type Directory {
  /// These roles, and no other that the directory gave before.
  Wants(List(Held))
  /// The person left the company: every role goes.
  Gone
}

/// One change to write: the number that it gets in the log of its scope.
pub type RoleWrite {
  RoleWrite(scope: Scope, role: Option(Role), number: Int)
}

/// `by` is who the record names for the directory. Of two roles in one scope the
/// higher one counts. A role in a team that the directory did not give stays
/// until it wants a higher one there. A role in the company that a person gave
/// stays whatever the groups say: the directory would take it away with its own.
/// The last administrator stays in any case.
pub fn follow(
  now: List(Now),
  directory: Directory,
  member member: String,
  administrators administrators: List(String),
  by by: String,
) -> List(RoleWrite) {
  let wanted = case directory {
    Wants(wanted) -> highest(list.unique(wanted))
    Gone -> []
  }
  let kept = fn(scope, role) {
    domain.keeps_administrator(administrators, scope, member, role) != Ok(Nil)
  }
  let given =
    list.filter_map(wanted, fn(held) {
      let #(scope, role) = held
      use <- bool.guard(kept(scope, Some(role)), Error(Nil))
      let last = list.find(now, fn(now) { now.scope == scope })
      case last {
        Ok(Now(role: Some(current), ..)) if current == role -> Error(Nil)
        Ok(Now(role: Some(current), changed_by:, number:, ..)) ->
          case
            changed_by != by
            && { scope == Company || rank(current) > rank(role) }
          {
            True -> Error(Nil)
            False -> Ok(RoleWrite(scope, Some(role), number + 1))
          }
        Ok(Now(number:, ..)) -> Ok(RoleWrite(scope, Some(role), number + 1))
        Error(Nil) -> Ok(RoleWrite(scope, Some(role), 1))
      }
    })
  let taken =
    list.filter_map(now, fn(now) {
      let unwanted =
        now.role != None
        && !list.any(wanted, fn(held) { held.0 == now.scope })
        && { directory == Gone || now.changed_by == by }
      case unwanted && !kept(now.scope, None) {
        True -> Ok(RoleWrite(now.scope, None, now.number + 1))
        False -> Error(Nil)
      }
    })
  list.append(given, taken)
}

/// Who is an administrator once these changes of one person are written.
pub fn administrators_after(
  administrators: List(String),
  member: String,
  writes: List(RoleWrite),
) -> List(String) {
  use administrators, write <- list.fold(writes, administrators)
  use <- bool.guard(write.scope != Company, administrators)
  let others = list.filter(administrators, fn(other) { other != member })
  case write.role == Some(Lead) {
    True -> [member, ..others]
    False -> others
  }
}

/// Of two roles in one scope only the one that counts most stays.
fn highest(wanted: List(Held)) -> List(#(Scope, Role)) {
  use held <- list.filter_map(wanted)
  let Held(scope:, role:) = held
  let outranked =
    list.any(wanted, fn(other) {
      other.scope == scope && rank(other.role) > rank(role)
    })
  case outranked {
    True -> Error(Nil)
    False -> Ok(#(scope, role))
  }
}

/// A team has members and leads, the company auditors, operators and leads.
fn rank(role: Role) -> Int {
  case role {
    Member | Auditor -> 1
    Operator -> 2
    Lead -> 3
  }
}
