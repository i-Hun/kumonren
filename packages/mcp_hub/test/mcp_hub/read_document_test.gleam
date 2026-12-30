//// Grants, validation, and document reads on PostgreSQL.

import audit
import gleam/list
import gleam/string
import mcp_hub
import mcp_hub/add_document/sql as add_sql
import mcp_hub/domain
import mcp_hub/support
import pog

const body =
  "{\"report_id\":\"R-1\",\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},\"unit\":\"store\",\"rows\":[],\"secret\":\"hidden\"}"

const content =
  "{\"report_id\":\"R-1\",\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},\"unit\":\"store\",\"rows\":[]}"

fn read(
  database: pog.Connection,
  turn_id: String,
  document: String,
) -> Result(mcp_hub.Document, mcp_hub.Refusal) {
  mcp_hub.read_document(
    database,
    turn_id:,
    granted_tools: [mcp_hub.read_tool],
    tool: mcp_hub.read_tool,
    document:,
  )
}

pub fn a_granted_read_returns_the_content_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh_name()
  let assert Ok(mcp_hub.Added(sha256:)) =
    mcp_hub.add_document(database, name:, body:)
  assert read(database, support.fresh_turn(), name)
    == Ok(mcp_hub.Document(name:, sha256:, content:))
}

pub fn another_tool_is_denied_test() -> Nil {
  let database = support.no_database()
  let document = support.fresh_name()
  let denied = fn(tool: String, granted_tools: List(String)) {
    assert mcp_hub.read_document(
        database,
        turn_id: "turn-1",
        granted_tools:,
        tool:,
        document:,
      )
      == Error(mcp_hub.ToolDenied)
  }
  denied("atlas.write", [mcp_hub.read_tool])
  denied("atlas.read2", [mcp_hub.read_tool])
  denied(mcp_hub.read_tool, [])
  denied(mcp_hub.read_tool, ["atlas.write"])
  denied("ATLAS.READ", [mcp_hub.read_tool])
}

pub fn an_invalid_turn_is_refused_test() -> Nil {
  let database = support.no_database()
  list.each(["", "a b", "a/b", "ж", string.repeat("a", 65)], fn(turn_id) {
    assert read(database, turn_id, "atlas-a") == Error(mcp_hub.InvalidTurnId)
  })
}

pub fn invalid_names_are_unknown_without_a_database_test() -> Nil {
  let database = support.no_database()
  let names = [
    "",
    ".hidden",
    "../key.hex",
    "/pair/a.json",
    "a b",
    string.repeat("a", 129),
  ]
  list.each(names, fn(name) {
    assert read(database, "turn-1", name) == Error(mcp_hub.UnknownDocument)
  })
}

pub fn a_valid_but_unknown_name_is_unknown_test() -> Nil {
  use database <- support.with_database
  let turn = support.fresh_turn()
  assert read(database, turn, "reference.enc") == Error(mcp_hub.UnknownDocument)
  assert read(database, turn, "atlas-c.json") == Error(mcp_hub.UnknownDocument)
}

pub fn an_unavailable_database_can_be_retried_test() -> Nil {
  use database <- support.with_unavailable_database
  assert read(database, "turn-1", "atlas-a") == Error(mcp_hub.TryAgain)
}

pub fn a_corrupt_stored_document_cannot_be_read_test() -> Nil {
  use database <- support.with_database
  let turn = support.fresh_turn()
  let name = support.fresh_name()
  let malformed = "not a report"
  let assert Ok(_) =
    add_sql.insert_document(database, name, domain.digest(malformed), malformed)
  assert read(database, turn, name)
    == Error(mcp_hub.Failed("document " <> name <> " does not parse"))
  assert audit.events(database, turn) == Ok([])
}
