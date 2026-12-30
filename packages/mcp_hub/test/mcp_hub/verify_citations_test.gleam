//// Citation guards use the documents actually read by the turn.

import gleam/list
import gleam/string
import mcp_hub
import mcp_hub/add_document/sql as add_sql
import mcp_hub/domain
import mcp_hub/read_document/sql as read_sql
import mcp_hub/support
import pog

const body_a =
  "{\"report_id\":\"R-1\","
  <> "\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},"
  <> "\"unit\":\"store\","
  <> "\"rows\":[{\"store\":\"S-1\",\"sessions\":7,"
  <> "\"customer_email\":\"s01@example.invalid\",\"visits\":424242}],"
  <> "\"meta\":{\"agent\":\"syn-agent\"}}"

const body_b =
  "{\"report_id\":\"R-1\","
  <> "\"period\":{\"from\":\"2026-01-01\",\"to\":\"2026-01-02\"},"
  <> "\"unit\":\"store\","
  <> "\"rows\":[{\"store\":\"S-2\",\"sessions\":9,\"revenue_rub\":100}]}"

const pointer = "/rows/0/sessions"

fn read(database: pog.Connection, turn_id: String, body: String) -> String {
  let document = support.fresh_name()
  let assert Ok(mcp_hub.Added(_)) =
    mcp_hub.add_document(database, name: document, body:)
  let assert Ok(_) =
    mcp_hub.read_document(
      database,
      turn_id:,
      granted_tools: [mcp_hub.read_tool],
      tool: mcp_hub.read_tool,
      document:,
    )
  document
}

pub fn guard_blocks_leaks_and_faults_test() -> Nil {
  use database <- support.with_database
  let turn = support.fresh_turn()
  let a = read(database, turn, body_a)
  let b = read(database, turn, body_b)
  let unread = support.fresh_name()
  let assert Ok(mcp_hub.Added(_)) =
    mcp_hub.add_document(database, name: unread, body: body_a)
  let checked = fn(citations) {
    mcp_hub.verify_citations(database, turn_id: turn, citations:)
  }
  let bad = [
    // Forbidden fields and their true values.
    mcp_hub.citation(a, "/rows/0/customer_email", 0),
    mcp_hub.citation(a, "/meta/agent", 0),
    mcp_hub.citation(a, "/rows/0/visits", 424_242),
    // A pointer that is not in the report.
    mcp_hub.citation(a, "/rows/9/sessions", 7),
    mcp_hub.citation(a, "/rows/-1/sessions", 7),
    mcp_hub.citation(a, "/rows/00/sessions", 7),
    mcp_hub.citation(a, "", 7),
    // A string field.
    mcp_hub.citation(a, "/rows/0/store", 1),
    // The right place with another value.
    mcp_hub.citation(a, pointer, 8),
    // A document this turn has not read.
    mcp_hub.citation(unread, pointer, 7),
    // A value of another read document in this place.
    mcp_hub.citation(b, pointer, 7),
  ]
  list.each(bad, fn(citation) {
    assert checked([citation]) == Error(mcp_hub.InvalidCitation(0))
  })

  let good = [
    mcp_hub.citation(a, pointer, 7),
    mcp_hub.citation(b, pointer, 9),
    mcp_hub.citation(b, "/rows/0/revenue_rub", 100),
  ]
  assert checked(good) == Ok(Nil)

  // The first bad citation decides, after good ones too.
  let invented = mcp_hub.citation(a, "/rows/9/sessions", 7)
  assert checked([mcp_hub.citation(a, pointer, 7), invented])
    == Error(mcp_hub.InvalidCitation(1))
  assert checked([
      mcp_hub.citation(a, "/rows/0/customer_email", 0),
      mcp_hub.citation(b, pointer, 9),
    ])
    == Error(mcp_hub.InvalidCitation(0))
}

pub fn an_empty_list_needs_no_database_test() -> Nil {
  let database = support.no_database()
  assert mcp_hub.verify_citations(database, turn_id: "turn-1", citations: [])
    == Ok(Nil)
}

pub fn an_invalid_turn_is_refused_test() -> Nil {
  let database = support.no_database()
  list.each(["", "a b", "a/b", "ж", string.repeat("a", 65)], fn(turn_id) {
    assert mcp_hub.verify_citations(database, turn_id:, citations: [])
      == Error(mcp_hub.InvalidTurnId)
  })
}

pub fn a_stored_document_that_does_not_parse_is_a_defect_test() -> Nil {
  use database <- support.with_database
  let name = support.fresh_name()
  let turn = support.fresh_turn()
  let malformed = "not a report"
  let assert Ok(_) =
    add_sql.insert_document(database, name, domain.digest(malformed), malformed)
  let assert Ok(_) = read_sql.record_read(database, turn, name)
  let citations = [mcp_hub.citation(name, pointer, 7)]
  assert mcp_hub.verify_citations(database, turn_id: turn, citations:)
    == Error(mcp_hub.Failed("document " <> name <> " does not parse"))
}

pub fn an_unavailable_database_can_be_retried_test() -> Nil {
  use database <- support.with_unavailable_database
  let citations = [mcp_hub.citation("atlas-a", pointer, 7)]
  assert mcp_hub.verify_citations(database, turn_id: "turn-1", citations:)
    == Error(mcp_hub.TryAgain)
}
