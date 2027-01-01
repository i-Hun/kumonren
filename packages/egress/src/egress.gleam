//// Which hosts the sandboxes of a team may reach. The operator sets
//// the ceiling where the sandboxes run; everything here only narrows it. A list
//// is read anew for every operation of a sandbox, so a change needs no restart.

import egress/lists/postgres as lists
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import sandbox
import storage

/// The scope of everyone who has no list of their own.
pub const company = "company"

/// Why a text is no list of hosts.
pub type InvalidHost =
  sandbox.InvalidHost

/// Reads hosts with commas between them, such as those of a form: `name`,
/// `name:port` and `*.name`. No address, and none that is private.
pub fn names(text: String) -> Result(List(String), InvalidHost) {
  sandbox.host_names(text)
}

/// The list of a scope, `None` when it has none.
pub fn find(
  database: pog.Connection,
  scope: String,
) -> Result(Option(List(String)), storage.Failure) {
  lists.find(database, scope)
}

/// Every scope that has a list, with its hosts.
pub const every = lists.every

/// Keeps the list of `company` or `team/<name>`, or takes it away with `None`.
/// The caller checks the right to do so, and passes the transaction that also
/// writes the action log.
pub fn set(
  transaction: pog.Connection,
  scope: String,
  hosts: Option(List(String)),
) -> Result(Nil, storage.Failure) {
  lists.set(transaction, scope, hosts)
}

/// Adds a checked host only if this scope already has its own list. As for
/// `set`, the caller authorizes and records the change in this transaction.
pub const append = lists.append

/// What one operation may reach: the list of the team of the conversation, or
/// that of the company, narrowed by what each of the agents names. `None` is the
/// whole ceiling of the operator.
pub fn allowed(
  database: pog.Connection,
  team team: Option(String),
  agents agents: List(Option(List(String))),
) -> Result(Option(List(String)), storage.Failure) {
  use of_team <- result.try(case team {
    Some(team) -> find(database, team)
    None -> Ok(None)
  })
  use of_scope <- result.map(case of_team {
    Some(_) -> Ok(of_team)
    None -> find(database, company)
  })
  list.fold(agents, of_scope, sandbox.both)
}
