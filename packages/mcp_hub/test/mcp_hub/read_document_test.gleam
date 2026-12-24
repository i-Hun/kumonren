//// Behaviour of the read slice with a fake store. No database needed.

import gleam/string
import mcp_hub/domain
import mcp_hub/ports
import mcp_hub/read_document/handler

const content =
  "{\"report_id\":\"R-1\",\"period\":{},\"unit\":\"store\",\"rows\":[]}"

fn store_with(
  read: fn(String, String) -> Result(ports.Read, ports.StoreError),
) -> ports.DocumentStore {
  ports.DocumentStore(
    add: fn(_, _, _) { panic as "the read slice must not add" },
    read: read,
    documents_read_by: fn(_) {
      panic as "the read slice must not list documents"
    },
  )
}

/// A store that fails the test as soon as it is called.
fn unreachable() -> ports.DocumentStore {
  store_with(fn(_, _) { panic as "the store must not be called" })
}

fn answering(read: ports.Read) -> ports.DocumentStore {
  store_with(fn(_, _) { Ok(read) })
}

fn fails(error: ports.StoreError) -> ports.DocumentStore {
  store_with(fn(_, _) { Error(error) })
}

fn command(
  tool: String,
  granted_tools: List(String),
  document: String,
) -> handler.Command {
  handler.Command(turn_id: "turn-1", granted_tools:, tool:, document:)
}

fn granted(tool: String) -> List(String) {
  [tool]
}

fn found(name: String) -> ports.Read {
  ports.Read(name: name, sha256: "sha-1", content: content)
}

pub fn a_granted_read_returns_the_content_test() -> Nil {
  assert handler.handle(
      answering(found("atlas-a")),
      command(domain.read_tool, granted(domain.read_tool), "atlas-a"),
    )
    == Ok(handler.Document(name: "atlas-a", sha256: "sha-1", content: content))
}

pub fn another_tool_is_denied_test() -> Nil {
  let denied = fn(tool: String, granted_tools: List(String)) {
    let assert Error(handler.ToolDenied) =
      handler.handle(unreachable(), command(tool, granted_tools, "atlas-a"))
    Nil
  }
  denied("atlas.write", granted(domain.read_tool))
  denied("atlas.read2", granted(domain.read_tool))
  denied(domain.read_tool, [])
  denied(domain.read_tool, ["atlas.write"])
  denied("ATLAS.READ", granted(domain.read_tool))
}

pub fn an_invalid_turn_is_refused_test() -> Nil {
  let refused = fn(turn_id: String) {
    let store = store_with(fn(_, _) { panic as "the store must not be called" })
    let assert Error(handler.InvalidTurnId) =
      handler.handle(
        store,
        handler.Command(
          turn_id:,
          granted_tools: granted(domain.read_tool),
          tool: domain.read_tool,
          document: "atlas-a",
        ),
      )
    Nil
  }
  refused("")
  refused("a b")
  refused("a/b")
  refused("ж")
  refused(string.repeat("a", 65))
}

pub fn unknown_or_invalid_names_are_unknown_test() -> Nil {
  let store = unreachable()
  let unknown = fn(name: String) {
    let assert Error(handler.UnknownDocument) =
      handler.handle(
        store,
        command(domain.read_tool, granted(domain.read_tool), name),
      )
    Nil
  }
  unknown("")
  unknown(".hidden")
  unknown("../key.hex")
  unknown("/pair/a.json")
  unknown("a b")
  unknown(string.repeat("a", 129))
}

pub fn a_valid_but_unknown_name_is_unknown_test() -> Nil {
  assert handler.handle(
      answering(ports.Unknown),
      command(domain.read_tool, granted(domain.read_tool), "reference.enc"),
    )
    == Error(handler.UnknownDocument)
  assert handler.handle(
      answering(ports.Unknown),
      command(domain.read_tool, granted(domain.read_tool), "atlas-c.json"),
    )
    == Error(handler.UnknownDocument)
}

pub fn store_errors_stay_typed_test() -> Nil {
  let command = command(domain.read_tool, granted(domain.read_tool), "atlas-a")
  assert handler.handle(fails(ports.StoreUnavailable), command)
    == Error(handler.TryAgain)
  assert handler.handle(fails(ports.StoreDefect("x")), command)
    == Error(handler.Failed("x"))
}
