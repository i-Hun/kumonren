//// How much an agent does on its own (ADR-0079): one level for the whole
//// installation. Nothing that a model, a page or a program says changes it.

import mcp_hub
import pog

pub type Autonomy {
  /// Nobody is asked about a call.
  Full
  /// A person is asked only about what cannot be taken back.
  Reversible
  /// A person is asked about every tool that the catalog marks.
  Read
}

const name = "KUMOREN_AUTONOMY"

/// Not set means full. A word that is not a level is an error, never a level.
pub fn read(
  get: fn(String) -> Result(String, Nil),
) -> Result(Autonomy, String) {
  case get(name) {
    Error(Nil) | Ok("full") -> Ok(Full)
    Ok("reversible") -> Ok(Reversible)
    Ok("read") -> Ok(Read)
    Ok(_) -> Error(name)
  }
}

pub fn text(autonomy: Autonomy) -> String {
  case autonomy {
    Full -> "full"
    Reversible -> "reversible"
    Read -> "read"
  }
}

/// Whether a person is asked about a call that is more than reading. `final` says
/// that it cannot be taken back.
pub fn asks(autonomy: Autonomy, final final: Bool) -> Bool {
  case autonomy {
    Full -> False
    Reversible -> final
    Read -> True
  }
}

/// Whether a person accepts what the agent did for a task of a team.
pub fn needs_acceptance(autonomy: Autonomy) -> Bool {
  autonomy != Full
}

/// The catalog of MCP servers with the questions of this level.
pub fn catalog(db: pog.Connection, autonomy: Autonomy) -> mcp_hub.Catalog {
  mcp_hub.catalog(db) |> mcp_hub.asking(asks(autonomy, final: _))
}
