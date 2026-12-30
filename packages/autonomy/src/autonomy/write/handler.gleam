//// A person changes how much their agent decides: what is kept and
//// what a change takes with it. Every call uses the transaction of the caller.

import autonomy/write/decision.{type Aspect, type Mode, type Value}
import autonomy/write/postgres
import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result
import pog.{type Connection} as _

/// The most tools with a rule of their own that one person has.
pub const max_tools = 100

pub fn choose_mode(
  transaction: Connection,
  person: String,
  mode: Mode,
) -> Result(Nil, postgres.WriteFailure) {
  use chosen <- result.try(postgres.lock_mode(transaction, person))
  let change = decision.mode_change(chosen, mode)
  use <- bool.guard(change == decision.KeepMode, Ok(Nil))
  use Nil <- result.try(postgres.set_mode(transaction, person, mode))
  use <- bool.guard(change == decision.SaveMode, Ok(Nil))
  use Nil <- result.try(postgres.drop_differences(transaction, person))
  postgres.drop_tools(transaction, person)
}

pub fn lower(
  transaction: Connection,
  person: String,
  mode: Mode,
) -> Result(Nil, postgres.WriteFailure) {
  use _ <- result.try(postgres.lock_mode(transaction, person))
  postgres.set_mode(transaction, person, mode)
}

pub fn set_aspect(
  transaction: Connection,
  person: String,
  aspect: Aspect,
  value: Value,
) -> Result(Nil, postgres.WriteFailure) {
  use chosen <- result.try(postgres.lock_mode(transaction, person))
  case decision.follows_mode(chosen, aspect, value) {
    True -> postgres.drop_difference(transaction, person, aspect)
    False -> postgres.put_difference(transaction, person, aspect, value)
  }
}

pub fn reset_aspect(
  transaction: Connection,
  person: String,
  aspect: Aspect,
) -> Result(Nil, postgres.WriteFailure) {
  use _ <- result.try(postgres.lock_mode(transaction, person))
  postgres.drop_difference(transaction, person, aspect)
}

pub fn reset(
  transaction: Connection,
  person: String,
) -> Result(Nil, postgres.WriteFailure) {
  use _ <- result.try(postgres.lock_mode(transaction, person))
  postgres.drop_differences(transaction, person)
}

pub type ToolRefusal {
  TooManyTools
  NotStored(postgres.WriteFailure)
}

pub fn set_tool(
  transaction: Connection,
  person: String,
  tool: String,
  value: Option(Value),
) -> Result(Nil, ToolRefusal) {
  use _ <- result.try(
    postgres.lock_mode(transaction, person)
    |> result.map_error(NotStored),
  )
  case value {
    None ->
      postgres.drop_tool(transaction, person, tool)
      |> result.map_error(NotStored)
    Some(value) -> {
      use others <- result.try(
        postgres.other_tools(transaction, person, tool)
        |> result.map_error(NotStored),
      )
      use <- bool.guard(others >= max_tools, Error(TooManyTools))
      postgres.put_tool(transaction, person, tool, value)
      |> result.map_error(NotStored)
    }
  }
}
