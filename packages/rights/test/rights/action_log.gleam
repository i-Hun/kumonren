//// Reads the action log of `audit` for the tests of this module.

import audit
import gleam/list
import gleam/option.{type Option}
import pog

/// The entries about this target, in the order they were written.
pub fn about(db: pog.Connection, target: String) -> List(audit.Action) {
  from(db, 0) |> list.filter(fn(action) { action.target == target })
}

fn from(db: pog.Connection, after: Int) -> List(audit.Action) {
  let assert Ok(page) = audit.actions(db, after:, limit: 500)
  case list.last(page) {
    Ok(last) ->
      list.append(
        list.map(page, fn(record) { record.action }),
        from(db, last.id),
      )
    Error(Nil) -> []
  }
}

pub type Who =
  #(String, audit.Actor, Option(String), audit.Outcome)

/// Name, actor, on whose behalf and outcome of each entry about this target.
pub fn who(db: pog.Connection, target: String) -> List(Who) {
  list.map(about(db, target), fn(action) {
    #(action.name, action.actor, action.on_behalf_of, action.outcome)
  })
}
