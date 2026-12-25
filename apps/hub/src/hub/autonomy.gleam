//// How much an agent does on its own (ADR-0079): one level for the whole
//// installation. Nothing that a model, a page or a program says changes it.

import gleam/option.{type Option, None, Some}
import mcp_hub
import pog

/// How much an agent does without asking.
pub type Autonomy {
  /// Nobody is asked about a call.
  Full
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
    Some("reversible") -> Ok(Reversible)
    Some("read") -> Ok(Read)
    Some(_) -> Error(NotALevel(name))
  }
}

/// The word of the setting.
pub fn text(autonomy: Autonomy) -> String {
  case autonomy {
    Full -> "full"
    Reversible -> "reversible"
    Read -> "read"
  }
}

/// Whether a person is asked about a call that is more than reading.
pub fn asks(autonomy: Autonomy, undo undo: Undo) -> Bool {
  case autonomy {
    Full -> False
    Reversible -> undo == CannotBeTakenBack
    Read -> True
  }
}

/// Whether a person accepts what the agent did for a task of a team.
pub fn needs_acceptance(autonomy: Autonomy) -> Bool {
  autonomy != Full
}

/// The catalog of MCP servers with the questions of this level.
pub fn catalog(db: pog.Connection, autonomy: Autonomy) -> mcp_hub.Catalog {
  use mode <- mcp_hub.asking(mcp_hub.catalog(db))
  let undo = case mode == mcp_hub.ask_alone {
    True -> CannotBeTakenBack
    False -> CanBeTakenBack
  }
  asks(autonomy, undo:)
}
