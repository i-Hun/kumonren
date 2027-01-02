//// How much an agent does on its own: one level for the whole
//// installation. Nothing that a model, a page or a program says changes it.

import approval_rules
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub
import person_autonomy.{type Aspect, type Level}
import pog

/// How much an agent does without asking.
pub type Autonomy {
  /// Nobody is asked about a call.
  Full
  /// A person is asked about critical actions, whatever mode they choose: a
  /// tool that destroys, and what asks in the mode `full` of a person.
  Critical
  /// A person is asked only about what cannot be taken back.
  Reversible
  /// A person is asked about every tool that the catalog marks.
  Read
}

/// Whether what a call did can be undone.
pub type Undo {
  CanBeTakenBack
  CannotBeTakenBack
}

/// Why the setting gives no level. Its value is not told.
pub type LevelError {
  /// The value of the setting with this name is no level.
  NotALevel(name: String)
}

const name = "KUMONREN_AUTONOMY"

/// Not set means full. A word that is not a level is an error, never a level.
pub fn read(get: fn(String) -> Option(String)) -> Result(Autonomy, LevelError) {
  case get(name) {
    None | Some("full") -> Ok(Full)
    Some("critical") -> Ok(Critical)
    Some("reversible") -> Ok(Reversible)
    Some("read") -> Ok(Read)
    Some(_) -> Error(NotALevel(name))
  }
}

/// The word of the setting.
pub fn text(autonomy: Autonomy) -> String {
  case autonomy {
    Full -> "full"
    Critical -> "critical"
    Reversible -> "reversible"
    Read -> "read"
  }
}

/// The level as a limit for the choices of a person.
pub fn ceiling(autonomy: Autonomy) -> Level {
  case autonomy {
    Full -> person_autonomy.Unlimited
    Critical -> person_autonomy.CriticalOnly
    Reversible -> person_autonomy.ReversibleOnly
    Read -> person_autonomy.ReadOnly
  }
}

pub fn of_ceiling(level: Level) -> Autonomy {
  case level {
    person_autonomy.Unlimited -> Full
    person_autonomy.CriticalOnly -> Critical
    person_autonomy.ReversibleOnly -> Reversible
    person_autonomy.ReadOnly -> Read
  }
}

/// Whether a person is asked about a call that is more than reading.
pub fn asks(autonomy: Autonomy, undo undo: Undo) -> Bool {
  case autonomy {
    Full -> False
    Critical | Reversible -> undo == CannotBeTakenBack
    Read -> True
  }
}

/// Whether a person accepts what the agent did for a task of a team.
pub fn needs_acceptance(autonomy: Autonomy) -> Bool {
  case autonomy {
    Full | Critical -> False
    Reversible | Read -> True
  }
}

/// Whether a person is asked about `send`, which no catalog marks.
pub fn asks_send(autonomy: Autonomy, ruled ruled: Bool) -> Bool {
  // A message is no critical action.
  ruled || { autonomy != Critical && asks(autonomy, undo: CannotBeTakenBack) }
}

/// Whether the level alone asks about a call that changes this.
pub fn asks_aspect(autonomy: Autonomy, changes: Option(Aspect)) -> Bool {
  let undo = case changes == Some(person_autonomy.Undo) {
    True -> CanBeTakenBack
    False -> CannotBeTakenBack
  }
  case autonomy {
    // The aspects that the level locks.
    Critical ->
      changes == Some(person_autonomy.Final)
      || changes == Some(person_autonomy.Machine)
    Full | Reversible | Read -> option.is_some(changes) && asks(autonomy, undo:)
  }
}

/// The rules could not be read now.
pub type RulesUnread {
  RulesUnread
}

/// The catalog of MCP servers with the questions of this level. A tool that a
/// rule names is asked about at every level.
pub fn catalog(
  database: pog.Connection,
  autonomy: Autonomy,
) -> mcp_hub.Catalog {
  use <- moded(mcp_hub.catalog(database), autonomy)
  rules_of(database)
}

pub fn rules_of(
  database: pog.Connection,
) -> Result(List(approval_rules.Rule), RulesUnread) {
  approval_rules.list(database) |> result.replace_error(RulesUnread)
}

/// The same for this catalog and the rules that `rules` gives.
pub fn moded(
  store: mcp_hub.Catalog,
  autonomy: Autonomy,
  rules: fn() -> Result(List(approval_rules.Rule), RulesUnread),
) -> mcp_hub.Catalog {
  use <- mcp_hub.asking(store)
  use rules <- result.map(rules() |> result.replace_error(mcp_hub.modes_unread))
  fn(tool, mode) { level_mode(autonomy, rules, tool, mode) }
}

/// The same as `moded`, with the questions that a person adds: `wants` says
/// whether they want one about this tool with this mark. What the level asks
/// about stays.
pub fn personal(
  store: mcp_hub.Catalog,
  autonomy: Autonomy,
  rules: fn() -> Result(List(approval_rules.Rule), RulesUnread),
  wants: fn(String, mcp_hub.Mode) -> Bool,
) -> mcp_hub.Catalog {
  use <- mcp_hub.asking(store)
  use rules <- result.map(rules() |> result.replace_error(mcp_hub.modes_unread))
  fn(tool, mark) {
    let level = level_mode(autonomy, rules, tool, mark)
    case level == mcp_hub.allow && wants(tool, mark), mark == mcp_hub.allow {
      False, _ -> level
      True, True -> mcp_hub.ask
      True, False -> mark
    }
  }
}

/// What a call needs before a person has a say.
fn level_mode(
  autonomy: Autonomy,
  rules: List(approval_rules.Rule),
  tool: String,
  mode: mcp_hub.Mode,
) -> mcp_hub.Mode {
  let ruled = option.is_some(approval_rules.approvers(rules, tool))
  let undo = case mode == mcp_hub.ask_alone {
    True -> CannotBeTakenBack
    False -> CanBeTakenBack
  }
  let marked = mode != mcp_hub.allow && asks(autonomy, undo:)
  case ruled && mode == mcp_hub.allow, ruled || marked {
    True, _ -> mcp_hub.ask
    False, True -> mode
    False, False -> mcp_hub.allow
  }
}
