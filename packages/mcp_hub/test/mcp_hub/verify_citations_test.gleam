//// Behaviour of the citation check with a fake store. No database needed.

import gleam/list
import gleam/string
import mcp_hub/ports
import mcp_hub/verify_citations/handler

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

fn store_with(
  documents_read_by: fn(String) ->
    Result(List(ports.Document), ports.StoreError),
) -> ports.DocumentStore {
  ports.DocumentStore(
    add: fn(_, _, _) { panic as "the check must not add" },
    read: fn(_, _) { panic as "the check must not read" },
    documents_read_by:,
  )
}

/// A store that fails the test as soon as it is called.
fn unreachable() -> ports.DocumentStore {
  store_with(fn(_) { panic as "the store must not be called" })
}

fn read(documents: List(ports.Document)) -> ports.DocumentStore {
  store_with(fn(_) { Ok(documents) })
}

fn fails(error: ports.StoreError) -> ports.DocumentStore {
  store_with(fn(_) { Error(error) })
}

fn document(name: String, body: String) -> ports.Document {
  ports.Document(name: name, sha256: "sha-1", body: body)
}

fn stored() -> List(ports.Document) {
  [document("atlas-a", body_a), document("atlas-b", body_b)]
}

fn citation(document: String, pointer: String, value: Int) -> handler.Citation {
  handler.Citation(document:, pointer:, value:)
}

fn command(
  turn_id: String,
  citations: List(handler.Citation),
) -> handler.Command {
  handler.Command(turn_id:, citations:)
}

fn checked(citations: List(handler.Citation)) -> Result(Nil, handler.Refusal) {
  handler.handle(read(stored()), command("turn-1", citations))
}

fn refused_at(citations: List(handler.Citation)) -> Int {
  let assert Error(handler.InvalidCitation(index:)) = checked(citations)
  index
}

pub fn guard_blocks_leaks_and_faults_test() -> Nil {
  let bad = [
    // Forbidden fields and their true values.
    citation("atlas-a", "/rows/0/customer_email", 0),
    citation("atlas-a", "/meta/agent", 0),
    citation("atlas-a", "/rows/0/visits", 424_242),
    // A pointer that is not in the report.
    citation("atlas-a", "/rows/9/sessions", 7),
    citation("atlas-a", "/rows/-1/sessions", 7),
    citation("atlas-a", "/rows/00/sessions", 7),
    citation("atlas-a", "", 7),
    // A string field.
    citation("atlas-a", "/rows/0/store", 1),
    // The right place with another value.
    citation("atlas-a", "/rows/0/sessions", 8),
    // A document this turn has not read.
    citation("atlas-c", "/rows/0/sessions", 7),
    // A value of another read document in this place.
    citation("atlas-b", "/rows/0/sessions", 7),
  ]
  list.each(bad, fn(citation) {
    assert refused_at([citation]) == 0
  })

  let good = [
    citation("atlas-a", "/rows/0/sessions", 7),
    citation("atlas-b", "/rows/0/sessions", 9),
    citation("atlas-b", "/rows/0/revenue_rub", 100),
  ]
  assert checked(good) == Ok(Nil)
  assert checked([]) == Ok(Nil)

  // The first bad citation decides, after good ones too.
  let invented = citation("atlas-a", "/rows/9/sessions", 7)
  assert refused_at([citation("atlas-a", "/rows/0/sessions", 7), invented]) == 1
  assert refused_at([
      citation("atlas-a", "/rows/0/customer_email", 0),
      citation("atlas-b", "/rows/0/sessions", 9),
    ])
    == 0
}

pub fn an_invalid_turn_is_refused_test() -> Nil {
  let refused = fn(turn_id: String) {
    let assert Error(handler.InvalidTurnId) =
      handler.handle(unreachable(), command(turn_id, []))
    Nil
  }
  refused("")
  refused("a b")
  refused("a/b")
  refused("ж")
  refused(string.repeat("a", 65))
}

pub fn a_stored_document_that_does_not_parse_is_a_defect_test() -> Nil {
  let assert Error(handler.Failed(detail)) =
    handler.handle(
      read([document("atlas-a", "not a report")]),
      command("turn-1", [citation("atlas-a", "/rows/0/sessions", 7)]),
    )
  assert string.contains(detail, "atlas-a")
}

pub fn store_errors_stay_typed_test() -> Nil {
  let citations = [citation("atlas-a", "/rows/0/sessions", 7)]
  assert handler.handle(
      fails(ports.StoreUnavailable),
      command("turn-1", citations),
    )
    == Error(handler.TryAgain)
  assert handler.handle(
      fails(ports.StoreDefect("x")),
      command("turn-1", citations),
    )
    == Error(handler.Failed("x"))
}
