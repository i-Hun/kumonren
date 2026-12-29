//// Public entry for the cost of many turns at once, for a list. `usage` is the
//// entry for one.

import gleam/dict.{type Dict}
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import usage
import usage/read_turn_cost/postgres

/// By turn id, one query for all. A turn without requests is not in it.
pub fn read(
  database: pog.Connection,
  turn_ids: List(String),
) -> Result(Dict(String, usage.TurnCost), storage.Failure) {
  use found <- result.map(usage.turn_costs(database, turn_ids))
  dict.from_list(found)
}

/// What the requests that a turn made used. A missing report is
/// `None`, never zero.
pub type Tokens {
  Tokens(
    input: Option(Int),
    output: Option(Int),
    /// The model that answered last.
    model: Option(String),
    /// A request of the turn has no report yet, or never got one.
    incomplete: Bool,
    /// Settled charges plus held maximums.
    cost_micro: Int,
  )
}

/// By turn id, one query for all. A turn without requests is not in it.
/// `payers` are the turns whose limits the requests may count against: the turns
/// themselves and the lead turns of their splits.
pub fn tokens(
  database: pog.Connection,
  turn_ids: List(String),
  payers payers: List(String),
) -> Result(Dict(String, Tokens), storage.Failure) {
  use found <- result.map(
    postgres.turn_tokens(
      database,
      turn_ids,
      payers,
      fn(input, output, model, partial, cost) {
        let count = fn(value) {
          case value < 0 {
            True -> None
            False -> Some(value)
          }
        }
        let model = case model {
          "" -> None
          _ -> Some(model)
        }
        Tokens(count(input), count(output), model, partial, cost)
      },
    ),
  )
  dict.from_list(found)
}
