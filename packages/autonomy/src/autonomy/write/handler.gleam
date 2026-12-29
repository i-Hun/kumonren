//// A person changes how much their agent decides: what is kept and
//// what a change takes with it. Every call is one transaction of the caller.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/result

/// The most tools with a rule of their own that one person has.
pub const max_tools = 100

/// The rules of the module that a change needs.
pub type Rules(mode, aspect, value) {
  Rules(
    /// The mode of a person who chose none.
    default: mode,
    /// Whether this value of the aspect is no difference from the mode.
    follows: fn(mode, aspect, value) -> Bool,
  )
}

pub type Command(mode, aspect, value) {
  ChooseMode(person: String, mode: mode)
  /// Only the mode: what the person changed in it stays.
  Lower(person: String, mode: mode)
  SetAspect(person: String, aspect: aspect, value: value)
  ResetAspect(person: String, aspect: aspect)
  /// Takes the differences of the aspects away, not the rules of the tools.
  Reset(person: String)
  /// `None` removes the rule.
  SetTool(person: String, tool: String, value: Option(value))
}

pub type StoreError {
  Unavailable
  Broken(detail: String)
}

pub type Store(mode, aspect, value) {
  Store(
    /// The mode that the person chose, if any. Their other writes wait.
    lock: fn(String) -> Result(Option(mode), StoreError),
    set_mode: fn(String, mode) -> Result(Nil, StoreError),
    drop_differences: fn(String) -> Result(Nil, StoreError),
    drop_tools: fn(String) -> Result(Nil, StoreError),
    put_difference: fn(String, aspect, value) -> Result(Nil, StoreError),
    drop_difference: fn(String, aspect) -> Result(Nil, StoreError),
    put_tool: fn(String, String, value) -> Result(Nil, StoreError),
    drop_tool: fn(String, String) -> Result(Nil, StoreError),
    /// How many rules the person has for tools other than this one.
    other_tools: fn(String, String) -> Result(Int, StoreError),
  )
}

pub type Refusal {
  TooManyTools
  NotStored(StoreError)
}

pub fn handle(
  store: Store(mode, aspect, value),
  rules: Rules(mode, aspect, value),
  command: Command(mode, aspect, value),
) -> Result(Nil, Refusal) {
  use chosen <- result.try(stored(store.lock(command.person)))
  let holds = option.unwrap(chosen, rules.default)
  case command {
    ChooseMode(person:, mode:) -> {
      use <- bool.guard(chosen == Some(mode), Ok(Nil))
      use Nil <- result.try(stored(store.set_mode(person, mode)))
      // To choose the default keeps what was changed in it.
      use <- bool.guard(mode == holds, Ok(Nil))
      stored({
        use Nil <- result.try(store.drop_differences(person))
        store.drop_tools(person)
      })
    }
    Lower(person:, mode:) -> stored(store.set_mode(person, mode))
    SetAspect(person:, aspect:, value:) ->
      stored(case rules.follows(holds, aspect, value) {
        True -> store.drop_difference(person, aspect)
        False -> store.put_difference(person, aspect, value)
      })
    ResetAspect(person:, aspect:) ->
      stored(store.drop_difference(person, aspect))
    Reset(person:) -> stored(store.drop_differences(person))
    SetTool(person:, tool:, value: None) ->
      stored(store.drop_tool(person, tool))
    SetTool(person:, tool:, value: Some(value)) -> {
      use others <- result.try(stored(store.other_tools(person, tool)))
      use <- bool.guard(others >= max_tools, Error(TooManyTools))
      stored(store.put_tool(person, tool, value))
    }
  }
}

fn stored(outcome: Result(value, StoreError)) -> Result(value, Refusal) {
  result.map_error(outcome, NotStored)
}
